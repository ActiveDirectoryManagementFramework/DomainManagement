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
			if ($_.Type -eq 'ShouldDelete') { 100 - $_.ADObject.DistinguishedName.Split(",").Count }
			else { 1000 + $_.Identity.Split(",").Count }
		}
		#endregion Sort Script
	}
	process
	{
		#region Process Configured OUs
		$results = :main foreach ($ouDefinition in $script:organizationalUnits.Values) {
			$resolvedDN = Resolve-String -Text $ouDefinition.DistinguishedName

			$resultDefaults = @{
				Server = $Server
				ObjectType = 'OrganizationalUnit'
				Identity = $resolvedDN
				Configuration = $ouDefinition
			}

			if (-not $ouDefinition.Present) {
				if ($adObject = Get-ADOrganizationalUnit @parameters -LDAPFilter "(distinguishedName=$resolvedDN)" -Properties Description, nTSecurityDescriptor) {
					New-TestResult @resultDefaults -Type Delete -ADObject $adObject
				}
				continue main
			}
			
			#region Case: Does not exist
			if (-not (Test-ADObject @parameters -Identity $resolvedDN)) {
				$oldNamedOUs = foreach ($oldDN in ($ouDefinition.OldNames | Resolve-String)) {
					foreach ($adOrgUnit in (Get-ADOrganizationalUnit @parameters -LDAPFilter "(distinguishedName=$oldDN)" -Properties Description, nTSecurityDescriptor)) {
						$adOrgUnit
					}
				}

				switch (($oldNamedOUs | Measure-Object).Count) {
					#region Case: No old version present
					0
					{
						if (-not $ouDefinition.Optional) {
							New-TestResult @resultDefaults -Type Create
						}
						continue main
					}
					#endregion Case: No old version present

					#region Case: One old version present
					1
					{
						New-TestResult @resultDefaults -Type Rename -ADObject $oldNamedOUs
						continue main
					}
					#endregion Case: One old version present

					#region Case: Too many old versions present
					default
					{
						New-TestResult @resultDefaults -Type MultipleOldOUs -ADObject $oldNamedOUs
						continue main
					}
					#endregion Case: Too many old versions present
				}
			}
			#endregion Case: Does not exist

			$propertiesNeeded = @('Description', 'gpOptions')
			if ($ouDefinition.Attributes) { $propertiesNeeded += $ouDefinition.Attributes.Keys }
			if ($ouDefinition.AttributesResolved) { $propertiesNeeded += $ouDefinition.AttributesResolved.Keys }
			$adObject = Get-ADOrganizationalUnit @parameters -Identity $resolvedDN -Properties $propertiesNeeded
			
			[System.Collections.ArrayList]$changes = @()
			Compare-Property -Property Description -Configuration $ouDefinition -ADObject $adObject -Changes $changes -Resolve -AsString -AsUpdate -Type OrganizationalUnit -Ignore $ouDefinition.AttributesIgnored
			foreach ($key in $ouDefinition.Attributes.Keys) {
				Compare-Property -Property $key -Configuration $ouDefinition.Attributes -ADObject $adObject -Changes $changes -Ignore $ouDefinition.AttributesIgnored -AsUpdate
			}
			foreach ($key in $ouDefinition.AttributesResolved.Keys) {
				Compare-Property -Property $key -Configuration $ouDefinition.AttributesResolved -ADObject $adObject -Changes $changes -Resolve -Ignore $ouDefinition.AttributesIgnored -AsUpdate
			}
			$gpInheritIntended = $null, 0
			if ($ouDefinition.BlockGPInheritance) { $gpInheritIntended = 1 }
			if ($adObject.gpOptions -notin $gpInheritIntended) {
				$null = $changes.Add(
					(New-Change -Property 'GPBlocked' -Identity $adObject.DistinguishedName -Type OrganizationalUnit -NewValue $ouDefinition.BlockGPInheritance -OldValue (-not $ouDefinition.BlockGPInheritance))
				)
			}

			if ($changes.Count) {
				New-TestResult @resultDefaults -Type Update -Changed $changes.ToArray() -ADObject $adObject
			}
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

		$resolvedConfiguredNames = $script:organizationalUnits.Values.DistinguishedName | Resolve-String

		$resultDefaults = @{
			Server = $Server
			ObjectType = 'OrganizationalUnit'
		}

		$resultsDelete = foreach ($existingOU in $foundOUs) {
			if ($existingOU.DistinguishedName -in $resolvedConfiguredNames) { continue } # Ignore configured OUs - they were previously configured for moving them, if they should not be in these containers
			
			New-TestResult @resultDefaults -Type Delete -ADObject $existingOU -Identity $existingOU.DistinguishedName
		}

		$results, $resultsDelete | Remove-PSFNull -Enumerate | Sort-Object $sortScript
		#endregion Process Managed Containers
	}
}