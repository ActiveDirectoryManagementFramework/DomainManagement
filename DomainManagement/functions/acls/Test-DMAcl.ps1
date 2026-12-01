function Test-DMAcl {
	<#
		.SYNOPSIS
			Tests whether the configured ACLs match a domain's configuration.
		
		.DESCRIPTION
			Tests whether the configured ACLs match a domain's configuration.
		
		.PARAMETER Server
			The server / domain to work with.
		
		.PARAMETER Credential
			The credentials to use for this operation.
		
		.EXAMPLE
			PS C:\> Test-DMGroup

			Tests whether the configured ACLs' state matches the current domain ACL setup.
	#>
	[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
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
		Assert-Configuration -Type Acls, AclByCategory, AclDefaultOwner -Cmdlet $PSCmdlet
		Set-DMDomainContext @parameters

		#region Functions
		function New-Change {
			[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '')]
			[CmdletBinding()]
			param (
				$Type,
				$OldValue,
				$NewValue,
				[string]
				$Identity,
				$OldSID,
				$NewSID
			)

			$changeItem = [PSCustomObject]@{
				PSTypeName = 'DomainManagement.Acl.Change'
				Type       = $Type
				Old        = $OldValue
				New        = $NewValue
				Identity   = $Identity
				OldSID     = $OldSID
				NewSID     = $NewSID
			}
			Add-Member -InputObject $changeItem -MemberType ScriptMethod -Name ToString -Value { '{0}->{1}' -f $this.Type, $this.New } -Force -PassThru
		}
		function Get-ChangeByCategory {
			[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseDeclaredVarsMoreThanAssignments', '')]
			[CmdletBinding()]
			param (
				$ADObject,

				$Category,

				$ResultDefaults,

				$Parameters
			)

			if ($Category.Ignore -eq 'All') { return }

			$aclObject = Get-AdsAcl @Parameters -Path $ADObject -EnableException
			[System.Collections.ArrayList]$changes = @()

			#region Owner Calculation
			if ($Category.Ignore -ne 'Owner') {
				# Ensure Owner Name is present - may not always resolve
				$ownerSID = $aclObject.GetOwner([System.Security.Principal.SecurityIdentifier])
				$intendedOwner = $null
				$simpleOwner = $true
				if ($Category.Owner -match '^__.+__$') {
					$simpleOwner = $false
					Invoke-PSFProtectedCommand -ActionString 'Test-DMAcl.ResolveOwner' -ActionStringValues $Category.Owner.Trim('_'), $ADObject.DistinguishedName -Target $Category -ScriptBlock {
						$ownerSet = Resolve-AdcPrivilegedGroupSet -Type $Category.Owner.Trim('_') @parameters
					} -Continue -PSCmdlet $PSCmdlet -Confirm:$false -WhatIf:$false
				}
				elseif ($Category.Owner -match '^<Parent(-(?<steps>\d+)){0,1}>$') {
					$steps = 1
					if ($matches.steps -as [int]) { $steps = $matches.steps -as [int] }
					$effectiveSteps = $steps

					$path = $ADObject.DistinguishedName
					while ($steps -gt 0) {
						$path = ($path -split '(?<=[^\\]),', 2)[1] # Split by ",", but only if there is not a backslash in front of it
						$steps--
					}
					if (-not $path -or $path -match '^DC=') {
						Write-PSFMessage -Level Warning -String 'Test-DMAcl.Error.NoParent' -StringValues $ADObject.DistinguishedName, $effectiveSteps -Target $ADObject -Data @{ Path = $path; Category = $Category } -FunctionName Get-DMAcl
						New-TestResult @resultDefaults -Type BadOwner
						continue
					}
					try { $intendedOwner = Get-ADObject @parameters -Identity $path -Properties ObjectSID, SamAccountName }
					catch {
						Write-PSFMessage -Level Warning -String 'Test-DMAcl.Error.ParentNotFound' -StringValues $ADObject.DistinguishedName, $effectiveSteps, $path -Target $ADObject -Data @{ Path = $path; Category = $Category } -FunctionName Get-DMAcl
						New-TestResult @resultDefaults -Type BadOwner
						continue
					}
					if (-not $intendedOwner.ObjectSID) {
						Write-PSFMessage -Level Warning -String 'Test-DMAcl.Error.ParentNoPrincipal' -StringValues $ADObject.DistinguishedName, $effectiveSteps, $path -Target $ADObject -Data @{ Path = $path; Category = $Category } -FunctionName Get-DMAcl
						New-TestResult @resultDefaults -Type BadOwner
						continue
					}
					$configuredSID = $intendedOwner.ObjectSID
				}
				else {
					$configuredSID = $Category.Owner | Resolve-String | Convert-AdcPrincipal @parameters -OutputType SID
				}

				$changeData = @{
					Identity = $ADObject.DistinguishedName
					Type     = 'Owner'
					OldValue = $aclObject.Owner
					OldSID   = $ownerSID
				}

				if ($simpleOwner) {
					if ("$ownerSID" -ne "$configuredSID") {
						$newName = $Category.Owner | Resolve-String
						if ($intendedOwner.SamAccountName) { $newName = $intendedOwner.SamAccountName }
						$null = $changes.Add((New-Change @changeData -NewValue $newName -NewSID $configuredSID))
					}
				}
				else {
					if ("$ownerSID" -notin $ownerSet.SIDs) {
						$null = $changes.Add((New-Change @changeData -NewValue ($Category.Owner | Resolve-String) -NewSID $ownerSet.DefaultSID))
					}
				}
			}
			#endregion Owner Calculation

			#region Inheritance Calculation
			if ($Category.Ignore -ne 'Inheritance') {
				if ($Category.NoInheritance -ne $aclObject.AreAccessRulesProtected) {
					# If AdminCount -eq 1, then inheritance should be disabled, no matter the configuration
					if (-not ($aclObject.AreAccessRulesProtected -and $ADObject.AdminCount)) {
						$null = $changes.Add((New-Change -Identity $ADObject -Type NoInheritance -OldValue $aclObject.AreAccessRulesProtected -NewValue $Category.NoInheritance))
					}
				}
			}
			#endregion Inheritance Calculation

			if ($changes.Count) {
				New-TestResult @resultDefaults -Identity $ADObject -Configuration $Category -Type Update -Changed $changes.ToArray() -ADObject $aclObject
			}
		}
		#endregion Functions
	}
	process {
		#region processing configuration
		foreach ($aclDefinition in $script:acls.Values) {
			# This config setting only exists so it is considered defined for the ContentMode scan below
			if ($aclDefinition.Ignore -eq 'All') { continue }

			$resolvedPath = Resolve-String -Text $aclDefinition.Path

			$resultDefaults = @{
				Server        = $Server
				ObjectType    = 'Acl'
				Identity      = $resolvedPath
				Configuration = $aclDefinition
			}

			
			if (-not (Test-ADObject @parameters -Identity $resolvedPath)) {
				if ($aclDefinition.Optional) { continue }
				Write-PSFMessage -String 'Test-DMAcl.ADObjectNotFound' -StringValues $resolvedPath -Tag 'panic', 'failed' -Target $aclDefinition
				New-TestResult @resultDefaults -Type 'MissingADObject'
				continue
			}

			try { $aclObject = Get-AdsAcl @parameters -Path $resolvedPath -EnableException }
			catch {
				if ($aclDefinition.Optional) { continue }
				Write-PSFMessage -String 'Test-DMAcl.NoAccess' -StringValues $resolvedPath -Tag 'panic', 'failed' -Target $aclDefinition -ErrorRecord $_
				New-TestResult @resultDefaults -Type 'NoAccess'
				continue
			}

			[System.Collections.ArrayList]$changes = @()

			#region Owner Calculation
			if ($aclDefinition.Ignore -ne 'Owner') {
				# Ensure Owner Name is present - may not always resolve
				$ownerSID = $aclObject.GetOwner([System.Security.Principal.SecurityIdentifier])
				$simpleOwner = $true
				$intendedOwner = $null
				if ($aclDefinition.Owner -match '^__.+__$') {
					$simpleOwner = $false
					Invoke-PSFProtectedCommand -ActionString 'Test-DMAcl.ResolveOwner' -ActionStringValues $aclDefinition.Owner.Trim('_'), $resolvedPath -Target $aclDefinition -ScriptBlock {
						$ownerSet = Resolve-AdcPrivilegedGroupSet -Type $aclDefinition.Owner.Trim('_') @parameters
					} -Continue -PSCmdlet $PSCmdlet -Confirm:$false -WhatIf:$false
				}
				elseif ($aclDefinition.Owner -match '^<Parent(-(?<steps>\d+)){0,1}>$') {
					$steps = 1
					if ($matches.steps -as [int]) { $steps = $matches.steps -as [int] }
					$effectiveSteps = $steps

					$path = $resolvedPath
					while ($steps -gt 0) {
						$path = ($path -split '(?<=[^\\]),', 2)[1] # Split by ",", but only if there is not a backslash in front of it
						$steps--
					}
					if (-not $path -or $path -match '^DC=') {
						Write-PSFMessage -Level Warning -String 'Test-DMAcl.Error.NoParent' -StringValues $resolvedPath, $effectiveSteps -Target $aclDefinition -Data @{ Path = $path }
						New-TestResult @resultDefaults -Type BadOwner
						continue
					}
					try { $intendedOwner = Get-ADObject @parameters -Identity $path -Properties ObjectSID, SamAccountName }
					catch {
						Write-PSFMessage -Level Warning -String 'Test-DMAcl.Error.ParentNotFound' -StringValues $resolvedPath, $effectiveSteps, $path -Target $aclDefinition -Data @{ Path = $path }
						New-TestResult @resultDefaults -Type BadOwner
						continue
					}
					if (-not $intendedOwner.ObjectSID) {
						Write-PSFMessage -Level Warning -String 'Test-DMAcl.Error.ParentNoPrincipal' -StringValues $resolvedPath, $effectiveSteps, $path -Target $aclDefinition -Data @{ Path = $path }
						New-TestResult @resultDefaults -Type BadOwner
						continue
					}
					$configuredSID = $intendedOwner.ObjectSID
				}
				else {
					$configuredSID = $aclDefinition.Owner | Resolve-String | Convert-AdcPrincipal @parameters -OutputType SID
				}

				$changeData = @{
					Identity = $resolvedPath
					Type     = 'Owner'
					OldValue = $aclObject.Owner
					OldSID   = $ownerSID
				}

				if ($simpleOwner) {
					if ("$ownerSID" -ne "$configuredSID") {
						$newName = $aclDefinition.Owner | Resolve-String
						if ($intendedOwner.SamAccountName) { $newName = $intendedOwner.SamAccountName }
						$null = $changes.Add((New-Change @changeData -NewValue $newName -NewSID $configuredSID))
					}
				}
				else {
					if ("$ownerSID" -notin $ownerSet.SIDs) {
						$null = $changes.Add((New-Change @changeData -NewValue ($aclDefinition.Owner | Resolve-String) -NewSID $ownerSet.DefaultSID))
					}
				}
			}
			#endregion Owner Calculation

			#region Inheritance Calculation
			if ($aclDefinition.Ignore -ne 'Inheritance') {
				if ($aclDefinition.NoInheritance -ne $aclObject.AreAccessRulesProtected) {
					$null = $changes.Add((New-Change -Identity $resolvedPath -Type NoInheritance -OldValue $aclObject.AreAccessRulesProtected -NewValue $aclDefinition.NoInheritance))
				}
			}
			#endregion Inheritance Calculation

			if ($changes.Count) {
				New-TestResult @resultDefaults -Type Update -Changed $changes.ToArray() -ADObject $aclObject
			}
		}
		#endregion processing configuration

		if ($script:contentMode.ExcludeComponents.ACLs) { return }

		#region check if all ADObjects are managed
		$foundADObjects = foreach ($searchBase in (Resolve-ContentSearchBase @parameters)) {
			Get-ADObject @parameters -LDAPFilter '(objectCategory=*)' -SearchBase $searchBase.SearchBase -SearchScope $searchBase.SearchScope -Properties AdminCount
		}
		
		$resolvedConfiguredPaths = $script:acls.Values.Path | Resolve-String
		$resultDefaults = @{
			Server     = $Server
			ObjectType = 'Acl'
		}

		$adDomain = Get-AdcDomain @parameters
		$policiesCN = 'CN=Policies,{0}' -f $adDomain.SystemsContainer

		$processed = @{ }
		foreach ($foundADObject in $foundADObjects) {
			# Do not process ownership of Group Policy objects in this component - that is what GPOwner is for (which also handles the filesystem side)
			if ($foundADObject.DistinguishedName -like "*,$policiesCN") { continue }

			# Prevent duplicate processing
			if ($processed[$foundADObject.DistinguishedName]) { continue }
			$processed[$foundADObject.DistinguishedName] = $true

			# Skip items that were defined in configuration, they were already processed
			if ($foundADObject.DistinguishedName -in $resolvedConfiguredPaths) { continue }
			
			if ($script:aclByCategory.Count -gt 0) {
				$category = Resolve-AdcObjectCategory -ADObject $foundADObject @parameters
				if ($matchingCategory = $category | Where-Object Name -In $script:aclByCategory.Keys | Select-Object -First 1) {
					Get-ChangeByCategory -ADObject $foundADObject -Category $script:aclByCategory[$matchingCategory.Name] -ResultDefaults $resultDefaults -Parameters $parameters
					continue
				}
			}

			if ($script:aclDefaultOwner) { Get-ChangeByCategory -ADObject $foundADObject -Category $script:aclDefaultOwner[0] -ResultDefaults $resultDefaults -Parameters $parameters }
			else { New-TestResult @resultDefaults -Type ShouldManage -ADObject $foundADObject -Identity $foundADObject.DistinguishedName }
		}
		#endregion check if all ADObjects are managed
	}
}