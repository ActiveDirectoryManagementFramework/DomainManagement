function Register-DMOrganizationalUnit {
	<#
	.SYNOPSIS
		Registers an organizational unit, defining it as a desired state.
	
	.DESCRIPTION
		Registers an organizational unit, defining it as a desired state.
	
	.PARAMETER Name
		Name of the OU to register.
		Subject to string insertion.
	
	.PARAMETER Description
		Description for the OU to register.
		Subject to string insertion.
	
	.PARAMETER Path
		The path to where the OU should be.
		Subject to string insertion.

	.PARAMETER Optional
		By default, organizational units must exist if defined.
		Setting this to true makes them optional instead - they will not be created but are tolerated if they exist.

	.PARAMETER BlockGPInheritance
		Whether GP Inheritance should be blocked on this OU.
		By default, Group Policy Inheritance is enabled.

	.PARAMETER Attributes
		Additional attributes that should be applied to the OU.
		Can be any attribute available to OUs, but some data types may not work out as intended.
		NOT Subject to string insertion.

	.PARAMETER AttributesResolved
		Additional attributes that should be applied to the OU.
		Can be any attribute available to OUs, but some data types may not work out as intended.
		Subject to string insertion.

	.PARAMETER AttributesIgnored
		Attributes that new objects may be deployed with (if specified), but that will not be tested for on existing objects.
	
	.PARAMETER OldNames
		Previous names the OU had.
		During invocation, if it is not found but an OU in the same path with a listed old name IS, it will be renamed.
		Subject to string insertion.

	.PARAMETER AcceptedNames
		Alternative, acceptable names.
		Use to prevent renaming the OU only in case the name is among this list (or the configured main name).
		Subject to string insertion.
	
	.PARAMETER Present
		Whether the OU should be present.
		Defaults to $true

	.PARAMETER ContextName
		The name of the context defining the setting.
		This allows determining the configuration set that provided this setting.
		Used by the ADMF, available to any other configuration management solution.
	
	.EXAMPLE
		PS C:\> Get-Content .\organizationalUnits.json | ConvertFrom-Json | Write-Output | Register-DMOrganizationalUnit

		Reads a json configuration file containing a list of objects with appropriate properties to import them as organizational unit configuration.
	#>
	[CmdletBinding()]
	param (
		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Name,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[AllowEmptyString()]
		[string]
		$Description,

		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Path,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[bool]
		$Optional,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[bool]
		$BlockGPInheritance,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		$Attributes,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		$AttributesResolved,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$AttributesIgnored,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$OldNames = @(),
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$AcceptedNames = @(),

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[bool]
		$Present = $true,

		[string]
		$ContextName = '<Undefined>'
	)
	
	process {
		$distinguishedName = 'OU={0},{1}' -f $Name, $Path
		$script:organizationalUnits[$distinguishedName] = [PSCustomObject]@{
			PSTypeName         = 'DomainManagement.OrganizationalUnit'
			DistinguishedName  = $distinguishedName
			Name               = $Name
			Description        = $Description
			Path               = $Path
			Optional           = $Optional
			BlockGPInheritance = $BlockGPInheritance
			Attributes         = $Attributes | ConvertTo-PSFHashtable
			AttributesResolved = $AttributesResolved | ConvertTo-PSFHashtable
			AttributesIgnored  = $AttributesIgnored
			OldNames           = $OldNames
			AcceptedNames = $AcceptedNames
			Present            = $Present
			ContextName        = $ContextName
		}
	}
}
