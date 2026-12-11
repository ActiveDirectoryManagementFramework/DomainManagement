function Test-DMOrganizationalUnit
{
	<#
		.SYNOPSIS
			Tests whether the configured OrganizationalUnit match a domain's configuration.
		
		.DESCRIPTION
			Tests whether the configured OrganizationalUnit match a domain's configuration.
		
		.PARAMETER Server
			The server / domain to work with.
		
		.PARAMETER Credential
			The credentials to use for this operation.
		
		.EXAMPLE
			PS C:\> Test-DMOrganizationalUnit

			Tests whether the configured OrganizationalUnits' state matches the current domain OrganizationalUnit setup.
	#>
	[Diagnostics.CodeAnalysis.SuppressMessageAttribute("PSAvoidUsingEmptyCatchBlock", "")]
	[CmdletBinding()]
	param (
		[PSFComputer]
		$Server,
		
		[PSCredential]
		$Credential
	)
	
	begin
	{
		$parameters = $PSBoundParameters | ConvertTo-PSFHashtable -Include Server, Credential
		$parameters['Debug'] = $false
		Assert-ADConnection @parameters -Cmdlet $PSCmdlet
		Invoke-Callback @parameters -Cmdlet $PSCmdlet
		Assert-Configuration -Type OrganizationalUnits -Cmdlet $PSCmdlet
		Set-DMDomainContext @parameters

		#region Sort Script
		$sortScript = {
			if ($_.Type -eq 'Delete') { 100 - $_.ADObject.DistinguishedName.Split(",").Count }
			else { 1000 + $_.Identity.Split(",").Count }
		}
		#endregion Sort Script
	}
	process
	{
		#region Process Configured OUs
		$oldOUsFound = [System.Collections.ArrayList]@()
		$results = :main foreach ($ouDefinition in $script:organizationalUnits.Values) {
			$resolvedDN = Resolve-String -Text $ouDefinition.DistinguishedName @parameters
			$acceptableNames = $ouDefinition.AcceptedNames | Resolve-String @parameters

			$resultDefaults = @{
				Server = $Server
				ObjectType = 'OrganizationalUnit'
				Identity = $resolvedDN
				Configuration = $ouDefinition
			}

			#region Resolve ADObject
			<#
			isCriticalSystemObject: To prevent us from deleting the Domain Controllers OU through bad configuration
			nTSecurityDescriptor: Delete actions during Invoke expect it, to remove the ACe that prevents accidental deletion
			#>
			$propertiesNeeded = @('Description', 'gpOptions', 'isCriticalSystemObject', 'nTSecurityDescriptor')
			if ($ouDefinition.Attributes) { $propertiesNeeded += $ouDefinition.Attributes.Keys }
			if ($ouDefinition.AttributesResolved) { $propertiesNeeded += $ouDefinition.AttributesResolved.Keys }

			$adObject = $null
			try { $adObject = Get-ADOrganizationalUnit @parameters -Identity $resolvedDN -Properties $propertiesNeeded -ErrorAction Stop }
			catch {
				$adObject = foreach ($oldName in @($ouDefinition.OldNames) + $ouDefinition.AcceptedNames | Format-String "OU={0},$($ouDefinition.Path)" | Resolve-String @parameters | Sort-Object -Unique) {
					try { Get-ADOrganizationalUnit @parameters -Identity $oldName -Properties $propertiesNeeded -ErrorAction Stop }
					catch { }
				}
				foreach ($item in $adObject) {
					if (-not $item) { continue }
					$null = $oldOUsFound.Add($item.DistinguishedName)
				}
			}
			#endregion Resolve ADObject

			#region Existence Considerations
			if (-not $adObject) {
				if ($ouDefinition.Present -and -not $ouDefinition.Optional) {
					New-TestResult @resultDefaults -Type Create
				}
				continue main
			}
			$resultDefaults.ADObject = $adObject
			if (@($adObject).Count -gt 1) {
				New-TestResult @resultDefaults -Type MultipleOldOUs
				continue main
			}
			if (-not $ouDefinition.Present) {
				if (-not $adObject.isCriticalSystemObject) {
					New-TestResult @resultDefaults -Type Delete
				}
				continue main
			}
			#endregion Existence Considerations

			#region Wrong Names
			$nameUpdates = @()
			if ($ouDefinition.AttributesIgnored -notcontains 'Name') {
				if (
					$adObject.Name -ne (Resolve-String -Text $ouDefinition.Name @parameters) -and
					$adObject.Name -notin $acceptableNames
				) {
					$nameUpdates += New-Change -Property Name -OldValue $adObject.Name -NewValue (Resolve-String -Text $ouDefinition.Name @parameters) -Identity $adObject -Type OrganizationalUnit
				}
			}
			if ($nameUpdates) {
				New-TestResult @resultDefaults -Type Rename -Changed $nameUpdates
			}
			#endregion Wrong Names
			
			#region Existing OUs, might need updates
			# $adObject contains the relevant object

			[System.Collections.ArrayList]$changes = @()
			$compare = @{
				Configuration = $ouDefinition
				ADObject      = $adObject
				Changes       = $changes
				AsUpdate      = $true
				Type          = 'OrganizationalUnit'
				Parameters    = $parameters
				Ignore        = $ouDefinition.AttributesIgnored
			}

			Compare-Property @compare -Property Description -Resolve -AsString

			$compare.Configuration = $ouDefinition.Attributes
			foreach ($key in $ouDefinition.Attributes.Keys) {
				Compare-Property @compare -Property $key
			}
			$compare.Configuration = $ouDefinition.AttributesResolved
			foreach ($key in $ouDefinition.AttributesResolved.Keys) {
				Compare-Property @compare -Property $key -Resolve
			}

			$gpInheritIntended = $null, 0
			if ($ouDefinition.BlockGPInheritance) { $gpInheritIntended = 1 }
			if ($adObject.gpOptions -notin $gpInheritIntended) {
				$null = $changes.Add(
					(New-Change -Property 'GPBlocked' -Identity $adObject.DistinguishedName -Type OrganizationalUnit -NewValue $ouDefinition.BlockGPInheritance -OldValue (-not $ouDefinition.BlockGPInheritance))
				)
			}

			if ($changes.Count) {
				New-TestResult @resultDefaults -Type Update -Changed $changes.ToArray()
			}
			#endregion Existing OUs, might need updates
		}
		#endregion Process Configured OUs

		if ($script:contentMode.ExcludeComponents.OrganizationalUnits) {
			$results | Sort-Object $sortScript
			return
		}

		#region Process Managed Containers
		$foundOUs = foreach ($searchBase in (Resolve-ContentSearchBase @parameters -IgnoreMissingSearchbase)) {
			Get-ADOrganizationalUnit @parameters -LDAPFilter '(!(isCriticalSystemObject=TRUE))' -SearchBase $searchBase.SearchBase -SearchScope $searchBase.SearchScope -Properties nTSecurityDescriptor | Where-Object DistinguishedName -Ne $searchBase.SearchBase
		}

		$resolvedConfiguredNames = $script:organizationalUnits.Values.DistinguishedName | Resolve-String @parameters

		$resultDefaults = @{
			Server = $Server
			ObjectType = 'OrganizationalUnit'
		}

		$resultsDelete = foreach ($existingOU in $foundOUs) {
			if ($existingOU.DistinguishedName -in $resolvedConfiguredNames) { continue } # Ignore configured OUs - they were previously configured for moving them, if they should not be in these containers
			if ($existingOU.DistinguishedName -in $oldOUsFound) { continue } # Ignore OUs flagged for renaming
			
			New-TestResult @resultDefaults -Type Delete -ADObject $existingOU -Identity $existingOU.DistinguishedName
		}

		$results, $resultsDelete | Remove-PSFNull -Enumerate | Sort-Object $sortScript
		#endregion Process Managed Containers
	}
}