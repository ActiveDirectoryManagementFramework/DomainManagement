function Test-DMGroup {
	<#
		.SYNOPSIS
			Tests whether the configured groups match a domain's configuration.
		
		.DESCRIPTION
			Tests whether the configured groups match a domain's configuration.
		
		.PARAMETER Server
			The server / domain to work with.
		
		.PARAMETER Credential
			The credentials to use for this operation.
		
		.EXAMPLE
			PS C:\> Test-DMGroup

			Tests whether the configured groups' state matches the current domain group setup.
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
		Assert-Configuration -Type Groups -Cmdlet $PSCmdlet
		Set-DMDomainContext @parameters
	}
	process {
		$oldNamesFound = @()
		:main foreach ($groupDefinition in $script:groups.Values) {
			$resolvedName = Resolve-String -Text $groupDefinition.SamAccountName
			$acceptableNames = $groupDefinition.AcceptedNames | Resolve-String
			$acceptableSamAccountNames = $groupDefinition.AcceptedSamAccountNames | Resolve-String

			$resultDefaults = @{
				Server        = $Server
				ObjectType    = 'Group'
				Identity      = $resolvedName
				Configuration = $groupDefinition
			}

			#region Resolve ADObject
			$propertiesNeeded = @('Description', 'isCriticalSystemObject', 'ObjectGUID')
			if ($groupDefinition.Attributes) { $propertiesNeeded += $groupDefinition.Attributes.Keys }
			if ($groupDefinition.AttributesResolved) { $propertiesNeeded += $groupDefinition.AttributesResolved.Keys }

			$adObject = $null
			if ($groupDefinition.Sid) {
				try { $adObject = Get-ADGroup @parameters -Identity (Resolve-String -Text $groupDefinition.SID) -Properties $propertiesNeeded -ErrorAction Stop }
				catch { }
			}
			else {
				try { $adObject = Get-ADGroup @parameters -Identity $resolvedName -Properties $propertiesNeeded -ErrorAction Stop }
				catch {
					$adObject = foreach ($oldName in (@($groupDefinition.OldNames) + $groupDefinition.AcceptedSamAccountNames | Resolve-String | Sort-Object -Unique)) {
						try { Get-ADGroup @parameters -Identity $oldName -Properties $propertiesNeeded -ErrorAction Stop }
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
				if ($groupDefinition.Present -and -not $groupDefinition.Optional) {
					New-TestResult @resultDefaults -Type Create
				}
				continue main
			}
			$resultDefaults.ADObject = $adObject
			if (@($adObject).Count -gt 1) {
				New-TestResult @resultDefaults -Type MultipleOldGroups
				continue main
			}
			if (-not $groupDefinition.Present) {
				if (-not $adObject.isCriticalSystemObject) {
					New-TestResult @resultDefaults -Type Delete
				}
				continue main
			}
			#endregion Existence Considerations

			#region Wrong Names
			$nameUpdates = @()
			if ($groupDefinition.AttributesIgnored -notcontains 'Name') {
				if (
					$adObject.Name -ne (Resolve-String -Text $groupDefinition.Name) -and
					$adObject.Name -notin $acceptableNames
				) {
					$nameUpdates += New-Change -Property Name -OldValue $adObject.Name -NewValue (Resolve-String -Text $groupDefinition.Name) -Identity $adObject -Type Group
				}
			}
			if ($groupDefinition.AttributesIgnored -notcontains 'SamAccountName') {
				if (
					$adObject.SamAccountName -ne $resolvedName -and
					$adObject.SamAccountName -notin $acceptableSamAccountNames
				) {
					$nameUpdates += New-Change -Property SamAccountName -OldValue $adObject.SamAccountName -NewValue $resolvedName -Identity $adObject -Type Group
				}
			}
			if ($nameUpdates) {
				New-TestResult @resultDefaults -Type Rename -Changed $nameUpdates
			}
			#endregion Wrong Names

			#region Existing Groups, might need updates
			# $adObject contains the relevant object
			[System.Collections.ArrayList]$changes = @()
			$compare = @{
				Configuration = $groupDefinition
				ADObject      = $adObject
				Changes       = $changes
				AsUpdate      = $true
				Type          = 'Group'
				Ignore        = $groupDefinition.AttributesIgnored
			}
			Compare-Property @compare -Property Description -Resolve
			Compare-Property @compare -Property Category -ADProperty GroupCategory
			Compare-Property @compare -Property Scope -ADProperty GroupScope

			$compare.Configuration = $groupDefinition.Attributes
			foreach ($attribute in $groupDefinition.Attributes.Keys) {
				Compare-Property @compare -Property $attribute
			}
			$compare.Configuration = $groupDefinition.AttributesResolved
			foreach ($attribute in $groupDefinition.AttributesResolved.Keys) {
				Compare-Property @compare -Property $attribute -Resolve
			}

			$ouPath = ($adObject.DistinguishedName -split ',', 2)[1]
			if ($ouPath -ne (Resolve-String -Text $groupDefinition.Path)) {
				$null = $changes.Add((New-Change -Property Path -OldValue $ouPath -NewValue (Resolve-String -Text $groupDefinition.Path) -Identity $adObject -Type Group))
			}
			if ($changes.Count) {
				New-TestResult @resultDefaults -Type Update -Changed $changes.ToArray()
			}
			#endregion Existing Groups, might need updates
		}

		if ($script:contentMode.ExcludeComponents.Groups) { return }

		$foundGroups = foreach ($searchBase in (Resolve-ContentSearchBase @parameters)) {
			Get-ADGroup @parameters -LDAPFilter '(!(isCriticalSystemObject=TRUE))' -SearchBase $searchBase.SearchBase -SearchScope $searchBase.SearchScope
		}

		$resolvedConfiguredNames = ($script:groups.Values | Where-Object { -not $_.Sid }).SamAccountName | Resolve-String
		$resolvedConfiguredSids = $script:groups.Values.Sid | Remove-PSFNull | Resolve-String
		$resultDefaults = @{
			Server     = $Server
			ObjectType = 'Group'
		}

		foreach ($existingGroup in $foundGroups) {
			if ($existingGroup.SamAccountName -in $oldNamesFound) { continue }
			if ($existingGroup.SamAccountName -in $resolvedConfiguredNames) { continue }
			if ($existingGroup.SID -in $resolvedConfiguredSids) { continue }
			if (1000 -ge ($existingGroup.SID -split '-')[-1]) { continue } # Ignore BuiltIn default groups

			New-TestResult @resultDefaults -Type Delete -ADObject $existingGroup -Identity $existingGroup.Name
		}
	}
}
