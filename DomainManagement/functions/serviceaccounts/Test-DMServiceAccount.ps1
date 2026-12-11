function Test-DMServiceAccount {
	<#
	.SYNOPSIS
		Tests whether the currently deployed service accoaunts match the configured desired state.
	
	.DESCRIPTION
		Tests whether the currently deployed service accoaunts match the configured desired state.
		Use Register-DMServiceAccount to define the desired state.
	
	.PARAMETER Server
		The server / domain to work with.
		
	.PARAMETER Credential
		The credentials to use for this operation.
	
	.EXAMPLE
		PS C:\> Test-DMServiceAccount -Server contoso.com
	
		Tests whether the service accounts in the contoso.com domain are compliant with the desired state.
#>
	[Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSAvoidUsingEmptyCatchBlock", "")]
	[CmdletBinding()]
	param (
		[PSFComputer]
		$Server,
		
		[PSCredential]
		$Credential
	)
	
	begin {
		$parameters = $PSBoundParameters | ConvertTo-PSFHashtable -Include Server, Credential
		$parameters['Debug'] = $false
		Assert-ADConnection @parameters -Cmdlet $PSCmdlet
		Invoke-Callback @parameters -Cmdlet $PSCmdlet
		Assert-Configuration -Type serviceAccounts -Cmdlet $PSCmdlet
		Set-DMDomainContext @parameters
	}
	process {
		#region Prepare Object Categories
		$rawCategories = $script:serviceAccounts.Values.ObjectCategory | Remove-PSFNull -Enumerate | Sort-Object -Unique
		$categories = @{ }
		foreach ($rawCategory in $rawCategories) {
			$categories[$rawCategory] = Find-AdcObjectCategoryItem -Name $rawCategory @parameters -Property SamAccountName
		}
		$renameCurrentSAM = @()
		#endregion Prepare Object Categories
		
		#region Process Configured Objects
		:main foreach ($serviceAccountDefinition in $script:serviceAccounts.Values) {
			$resolvedSamAccName = (Resolve-String -Text $serviceAccountDefinition.SamAccountName @parameters) -replace '\$*$', '$'
			$resolvedPath = Resolve-String -Text $serviceAccountDefinition.Path @parameters
			$acceptableNames = $serviceAccountDefinition.AcceptedNames | Resolve-String @parameters
			$acceptableSamAccountNames = $serviceAccountDefinition.AcceptedSamAccountNames | Resolve-String @parameters
			
			$resultDefaults = @{
				Server        = $Server
				ObjectType    = 'ServiceAccount'
				Identity      = $resolvedSamAccName
				Configuration = $serviceAccountDefinition
			}
			
			#region Resolve ADObject
			$adObject = $null
			try { $adObject = Get-ADServiceAccount @parameters -Identity $resolvedSamAccName -Properties * -ErrorAction Stop }
			catch {
				$adObject = foreach ($oldName in (@($serviceAccountDefinition.OldNames) + $serviceAccountDefinition.AcceptedSamAccountNames | Resolve-String @parameters | Sort-Object -Unique)) {
					try { Get-ADServiceAccount @parameters -Identity $oldName -Properties * -ErrorAction Stop }
					catch { }
				}
				foreach ($item in $adObject) {
					if (-not $item) { continue }
					$renameCurrentSAM += $item.SamAccountName
				}
			}
			if ($adObject) { $adObject = $adObject | Sort-Object ObjectGUID -Unique }
			#endregion Resolve ADObject

			#region Existence Considerations
			if (-not $adObject) {
				# 'Present' is an Enum, can be 'Undefined', which should not create a Create
				if ($serviceAccountDefinition.Present -eq 'true') {
					New-TestResult @resultDefaults -Type Create
				}
				continue main
			}
			$resultDefaults.ADObject = $adObject
			if (@($adObject).Count -gt 1) {
				New-TestResult @resultDefaults -Type MultipleOldGMSA
				continue main
			}
			$resultDefaults.Identity = $adObject.SamAccountName
			if ($serviceAccountDefinition.Present -eq 'False') {
				if (-not $adObject.isCriticalSystemObject) {
					New-TestResult @resultDefaults -Type Delete
				}
				continue main
			}
			#endregion Existence Considerations

			#region Wrong Names
			$nameUpdates = @()
			if ($serviceAccountDefinition.AttributesIgnored -notcontains 'Name') {
				if (
					$adObject.Name -ne (Resolve-String -Text $serviceAccountDefinition.Name @parameters) -and
					$adObject.Name -notin $acceptableNames
				) {
					$nameUpdates += New-Change -Property Name -OldValue $adObject.Name -NewValue (Resolve-String -Text $serviceAccountDefinition.Name @parameters) -Identity $adObject -Type ServiceAccount
				}
			}
			if ($serviceAccountDefinition.AttributesIgnored -notcontains 'SamAccountName') {
				if (
					$adObject.SamAccountName -ne $resolvedSamAccName -and
					$adObject.SamAccountName -notin $acceptableSamAccountNames
				) {
					$nameUpdates += New-Change -Property SamAccountName -OldValue $adObject.SamAccountName -NewValue $resolvedSamAccName -Identity $adObject -Type ServiceAccount
				}
			}
			if ($nameUpdates) {
				New-TestResult @resultDefaults -Type Rename -Changed $nameUpdates
			}
			#endregion Wrong Names

			#region Compare Common Properties
			$parentPath = $adObject.DistinguishedName -split '(?<=[^\\]),', 2 | Select-Object -Last 1
			if ($parentPath -ne $resolvedPath) {
				New-TestResult -Type Move @resultDefaults -Changed (New-Change -Type ServiceAccount -Property 'Path' -OldValue $parentPath -NewValue $resolvedPath -Identity $resolvedSamAccName)
			}
			
			[System.Collections.ArrayList]$changes = @()
			$common = @{
				Configuration = $serviceAccountDefinition
				Type          = 'ServiceAccount'
				ADObject      = $adObject
				Changes       = $changes
				Parameters    = $parameters
				Ignore        = $serviceAccountDefinition.AttributesIgnored
				AsUpdate      = $true
			}
			Compare-Property @common -Property DNSHostName -Resolve
			Compare-Property @common -Property Description -Resolve -AsString
			Compare-Property @common -Property DisplayName -Resolve -AsString
			if ($adObject.ServicePrincipalName -or $serviceAccountDefinition.ServicePrincipalName) {
				Compare-Property @common -Property ServicePrincipalName -Resolve
			}
			if ($serviceAccountDefinition.AttributesIgnored -notcontains 'KerberosEncryptionType' -and  $adObject.KerberosEncryptionType[0] -ne $serviceAccountDefinition.KerberosEncryptionType) {
				$null = $changes.Add((New-Change -Type 'ServiceAccount' -Property KerberosEncryptionType -OldValue $adObject.KerberosEncryptionType[0] -NewValue $serviceAccountDefinition.KerberosEncryptionType -Identity $adObject))
			}
			$common.Configuration = $serviceAccountDefinition.Attributes
			foreach ($key in $serviceAccountDefinition.Attributes.Keys) {
				Compare-Property @common -Property $key
			}
			$common.Configuration = $serviceAccountDefinition.AttributesResolved
			foreach ($key in $serviceAccountDefinition.AttributesResolved.Keys) {
				Compare-Property @common -Property $key -Resolve
			}
			
			if ($changes) {
				New-TestResult -Type Update @resultDefaults -Changed $changes
			}
			#endregion Compare Common Properties
			
			#region Enabled
			if ($serviceAccountDefinition.Enabled -ne 'Undefined') {
				if ($adObject.Enabled -and -not $serviceAccountDefinition.Enabled) {
					New-TestResult -Type Disable @resultDefaults -Changed (New-Change -Type ServiceAccount -Property Enabled -OldValue $true -NewValue $false -Identity $resolvedSamAccName)
				}
				if (-not $adObject.Enabled -and $serviceAccountDefinition.Enabled) {
					New-TestResult -Type Enable @resultDefaults -Changed (New-Change -Type ServiceAccount -Property Enabled -OldValue $false -NewValue $true -Identity $resolvedSamAccName)
				}
			}
			#endregion Enabled
			
			#region PrincipalsAllowedToRetrieveManagedPassword
			# Use SamAccountName rather than DistinguishedName as accounts may not yet have been moved to their correct container so DN might fail
			$currentPrincipals = ($adObject.PrincipalsAllowedToRetrieveManagedPassword | Get-ADObject @parameters -Properties SamAccountName -ErrorAction SilentlyContinue -ErrorVariable failed).SamAccountName
			foreach ($fail in $failed) {
				Write-PSFMessage -Level Warning -String 'Test-DMServiceAccount.Error.PrincipalNotFound' -StringValues $adObject.SamAccountName, $fail.TargetObject -Target $adObject
			}

			# Object Category
			$desiredPrincipals = @()
			foreach ($category in $serviceAccountDefinition.ObjectCategory) {
				$categories[$category].SamAccountName | ForEach-Object {
					$desiredPrincipals += $_
				}
			}
			
			# Direct Assignment
			foreach ($name in $serviceAccountDefinition.ComputerName | Resolve-String @parameters) {
				if ($name -notlike '*$') { $name = "$($name)$" }
				try {
					$null = Get-ADComputer @parameters -Identity $name -ErrorAction Stop
					$desiredPrincipals += $name
				}
				catch {
					Write-PSFMessage -Level Warning -String 'Test-DMServiceAccount.Computer.NotFound' -StringValues $name, $resolvedSamAccName -Target $serviceAccountDefinition -Tag error, failed, serviceaccount, computer
					continue
				}
			}
			
			# Optional Direct Assignment
			foreach ($name in $serviceAccountDefinition.ComputerNameOptional | Resolve-String @parameters) {
				if ($name -notlike '*$') { $name = "$($name)$" }
				try {
					$null = Get-ADComputer @parameters -Identity $name -ErrorAction Stop
					$desiredPrincipals += $name
				}
				catch {
					Write-PSFMessage -Level Verbose -String 'Test-DMServiceAccount.Computer.Optional.NotFound' -StringValues $name, $resolvedSamAccName -Target $serviceAccountDefinition -Tag error, failed, serviceaccount, computer
					continue
				}
			}
			
			# Direct Group Assignment
			foreach ($name in $serviceAccountDefinition.GroupName | Resolve-String @parameters) {
				try {
					$null = Get-ADGroup @parameters -Identity $name -ErrorAction Stop
					$desiredPrincipals += $name
				}
				catch {
					Write-PSFMessage -Level Warning -String 'Test-DMServiceAccount.Group.NotFound' -StringValues $name, $resolvedSamAccName -Target $serviceAccountDefinition -Tag error, failed, serviceaccount, group
					continue
				}
			}
			
			$principalChanges = @()
			foreach ($principal in $currentPrincipals) {
				if ($principal -in $desiredPrincipals) { continue }
				$principalChanges += New-Change -Type ServiceAccount -Property Principal -OldValue $principal -Identity $resolvedSamAccName -DisplayCode { 'Remove: {0}' -f $this.Old }
			}
			foreach ($principal in $desiredPrincipals) {
				if ($principal -in $currentPrincipals) { continue }
				$principalChanges += New-Change -Type ServiceAccount -Property Principal -NewValue $principal -Identity $resolvedSamAccName -DisplayCode { 'Add: {0}' -f $this.New }
			}
			if (-not $principalChanges) { continue }
			
			$principalChanges += New-Change -Type ServiceAccount -Property Principals -OldValue $currentPrincipals -NewValue $desiredPrincipals -Identity $resolvedSamAccName
			New-TestResult -Type PrincipalUpdate @resultDefaults -Changed $principalChanges
			#endregion PrincipalsAllowedToRetrieveManagedPassword
		}
		#endregion Process Configured Objects
		
		if ($script:contentMode.ExcludeComponents.ServiceAccounts) { return }

		#region Process Non-Configuted AD-Objects
		$foundServiceAccounts = foreach ($searchBase in (Resolve-ContentSearchBase @parameters)) {
			Get-ADServiceAccount @parameters -LDAPFilter '(!(isCriticalSystemObject=TRUE))' -SearchBase $searchBase.SearchBase -SearchScope $searchBase.SearchScope
		}
		
		$configuredNames = $script:serviceAccounts.Values.SamAccountName | Resolve-String @parameters | ForEach-Object {
			if ($_ -like '*$') { $_ }
			else { "$($_)$" }
		}
		
		$resultDefaults = @{
			Server     = $Server
			ObjectType = 'ServiceAccount'
		}
		
		foreach ($foundServiceAccount in $foundServiceAccounts) {
			if ($foundServiceAccount.SamAccountName -in $configuredNames) { continue }
			if ($foundServiceAccount.SamAccountName -in $renameCurrentSAM) { continue }
			
			New-TestResult @resultDefaults -Type Delete -Identity $foundServiceAccount.SamAccountName -ADObject $foundServiceAccount -Changed (New-Change -Identity $foundServiceAccount.SamAccountName -Property 'Exists' -OldValue $true -NewValue $false -Type ServiceAccount)
		}
		#endregion Process Non-Configuted AD-Objects
	}
}