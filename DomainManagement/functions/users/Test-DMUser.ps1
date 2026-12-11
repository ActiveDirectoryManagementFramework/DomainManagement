function Test-DMUser {
	<#
		.SYNOPSIS
			Tests whether the configured users match a domain's configuration.
		
		.DESCRIPTION
			Tests whether the configured users match a domain's configuration.
		
		.PARAMETER Server
			The server / domain to work with.
		
		.PARAMETER Credential
			The credentials to use for this operation.
		
		.EXAMPLE
			PS C:\> Test-DMUser

			Tests whether the configured users' state matches the current domain user setup.
	#>
	[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingEmptyCatchBlock', '')]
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
		Assert-Configuration -Type Users -Cmdlet $PSCmdlet
		Set-DMDomainContext @parameters
	}
	process {
		$oldNamesFound = @()
		#region Process Configured Users
		:main foreach ($userDefinition in $script:users.Values) {
			$resolvedSamAccName = Resolve-String @parameters -Text $userDefinition.SamAccountName
			$acceptableNames = $userDefinition.AcceptedNames | Resolve-String @parameters
			$acceptableSamAccountNames = $userDefinition.AcceptedSamAccountNames | Resolve-String @parameters

			$resultDefaults = @{
				Server        = $Server
				ObjectType    = 'User'
				Identity      = $resolvedSamAccName
				Configuration = $userDefinition
			}

			#region Resolve ADObject
			$propertiesNeeded = @('Description', 'PasswordNeverExpires', 'isCriticalSystemObject', 'ObjectGUID')
			if ($userDefinition.Attributes) { $propertiesNeeded += $userDefinition.Attributes.Keys }
			if ($userDefinition.AttributesResolved) { $propertiesNeeded += $userDefinition.AttributesResolved.Keys }

			$adObject = $null
			if ($userDefinition.Sid) {
				try { $adObject = Get-ADUser @parameters -Identity (Resolve-String -Text $userDefinition.SID @parameters) -Properties $propertiesNeeded -ErrorAction Stop }
				catch { }
			}
			else {
				try { $adObject = Get-ADUser @parameters -Identity $resolvedSamAccName -Properties $propertiesNeeded -ErrorAction Stop }
				catch {
					$adObject = foreach ($oldName in (@($userDefinition.OldNames) + $userDefinition.AcceptedSamAccountNames | Resolve-String @parameters | Sort-Object -Unique)) {
						try { Get-ADUser @parameters -Identity $oldName -Properties $propertiesNeeded -ErrorAction Stop }
						catch { }
					}
					foreach ($item in $adObject) {
						if (-not $item) { continue }
						$oldNamesFound += $item.SamAccountName
					}
				}
			}
			if ($adObject) { $adObject = $adObject | Sort-Object ObjectGUID -Unique }
			#endregion Resolve ADObject

			#region Existence Considerations
			if (-not $adObject) {
				# 'Present' is an Enum, can be 'Undefined', which should not create a Create
				if ($userDefinition.Present -eq 'true' -and -not $userDefinition.Optional) {
					New-TestResult @resultDefaults -Type Create
				}
				continue main
			}
			$resultDefaults.ADObject = $adObject
			$resultDefaults.Identity = $adObject.SamAccountName
			if (@($adObject).Count -gt 1) {
				New-TestResult @resultDefaults -Type MultipleOldUsers
				continue main
			}
			if ($userDefinition.Present -eq 'False') {
				if (-not $adObject.isCriticalSystemObject) {
					New-TestResult @resultDefaults -Type Delete
				}
				continue main
			}
			#endregion Existence Considerations

			#region Wrong Names
			$nameUpdates = @()
			if ($userDefinition.AttributesIgnored -notcontains 'Name') {
				if (
					$adObject.Name -ne (Resolve-String -Text $userDefinition.Name @parameters) -and
					$adObject.Name -notin $acceptableNames
				) {
					$nameUpdates += New-Change -Property Name -OldValue $adObject.Name -NewValue (Resolve-String -Text $userDefinition.Name @parameters) -Identity $adObject -Type User
				}
			}
			if ($userDefinition.AttributesIgnored -notcontains 'SamAccountName') {
				if (
					$adObject.SamAccountName -ne $resolvedSamAccName -and
					$adObject.SamAccountName -notin $acceptableSamAccountNames
				) {
					$nameUpdates += New-Change -Property SamAccountName -OldValue $adObject.SamAccountName -NewValue $resolvedSamAccName -Identity $adObject -Type User
				}
			}
			if ($nameUpdates) {
				New-TestResult @resultDefaults -Type Rename -Changed $nameUpdates
			}
			#endregion Wrong Names

			#region Existing Users, might need updates
			# $adObject contains the relevant object

			[System.Collections.ArrayList]$changes = @()
			$compare = @{
				Configuration = $userDefinition
				ADObject      = $adObject
				Changes       = $changes
				AsUpdate      = $true
				Type          = 'User'
				Parameters    = $parameters
				Ignore        = $userDefinition.AttributesIgnored
			}
			Compare-Property @compare -Property GivenName -Resolve -AsString
			Compare-Property @compare -Property Surname -Resolve -AsString
			if ($null -ne $userDefinition.Description) { Compare-Property @compare -Property Description -Resolve }
			Compare-Property @compare -Property PasswordNeverExpires -NullValue $false
			Compare-Property @compare -Property UserPrincipalName -Resolve -AsString
			$ouPath = ($adObject.DistinguishedName -split ',', 2)[1]
			if ($ouPath -ne (Resolve-String @parameters -Text $userDefinition.Path)) {
				$null = $changes.Add((New-Change -Property Path -OldValue $ouPath -NewValue (Resolve-String @parameters -Text $userDefinition.Path) -Identity $adObject -Type User))
			}
			if ($userDefinition.Enabled -notin 'Undefined', 'CreateDisabled') {
				Compare-Property @compare -Property Enabled
			}
			
			$compare.Configuration = $userDefinition.Attributes
			foreach ($attribute in $userDefinition.Attributes.Keys) {
				Compare-Property @compare -Property $attribute
			}
			$compare.Configuration = $userDefinition.AttributesResolved
			foreach ($attribute in $userDefinition.AttributesResolved.Keys) {
				Compare-Property @compare -Property $attribute -Resolve
			}

			if ($changes.Count) {
				New-TestResult @resultDefaults -Type Update -Changed $changes.ToArray()
			}
			#endregion Existing Users, might need updates
		}
		#endregion Process Configured Users

		#region Process Managed Containers
		$foundUsers = foreach ($searchBase in (Resolve-ContentSearchBase @parameters)) {
			Get-ADUser @parameters -LDAPFilter '(!(isCriticalSystemObject=TRUE))' -SearchBase $searchBase.SearchBase -SearchScope $searchBase.SearchScope
		}

		$resolvedConfiguredNames = ($script:users.Values | Where-Object { -not $_.Sid }).SamAccountName | Resolve-String @parameters
		$resolvedConfiguredSids = $script:users.Values.Sid | Remove-PSFNull | Resolve-String
		$exclusionPattern = $script:contentMode.UserExcludePattern -join '|'

		$resultDefaults = @{
			Server     = $Server
			ObjectType = 'User'
		}

		foreach ($existingUser in $foundUsers) {
			if ($existingUser.SamAccountName -in $resolvedConfiguredNames) { continue } # Ignore configured users - they were previously configured for moving them, if they should not be in these containers
			if ($existingUser.SamAccountName -in $oldNamesFound) { continue }
			if (1000 -ge ($existingUser.SID -split '-')[-1]) { continue } # Ignore BuiltIn default users
			if ($existingUser.SID -in $resolvedConfiguredSids) { continue }
			if ($exclusionPattern -and $existingUser.Name -match $exclusionPattern) { continue } # Skip whitelisted usernames

			New-TestResult @resultDefaults -Type Delete -ADObject $existingUser -Identity $existingUser.SamAccountName
		}
		#endregion Process Managed Containers
	}
}