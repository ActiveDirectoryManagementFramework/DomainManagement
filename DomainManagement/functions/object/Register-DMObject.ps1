function Register-DMObject {
	<#
	.SYNOPSIS
		Registers a generic object as the desired state for active directory.
	
	.DESCRIPTION
		Registers a generic object as the desired state for active directory.
		This allows defining custom objects not implemented as a commonly supported type.
	
	.PARAMETER Path
		The Path to the OU in which to place the object.
		Subject to string insertion.
	
	.PARAMETER Name
		Name of the object to define.
		Subject to string insertion.
	
	.PARAMETER ObjectClass
		The class of the object to define.
	
	.PARAMETER Attributes
		Attributes to include in the object.
		If you specify a hashtable, keys are mapped to attributes.
		If you specify another arbitrary object type, properties are mapped to attributes.

	.PARAMETER AttributesToResolve
		The names of all attributes in configuration, for which you want to perform string insertion, before comparing with the actual object in AD.

	.PARAMETER AttributesIgnored
		Attributes that new objects may be deployed with (if specified), but that will not be tested for on existing objects.

	.PARAMETER Present
		Whether the OU should be present.
		Defaults to $true

	.PARAMETER ContextName
		The name of the context defining the setting.
		This allows determining the configuration set that provided this setting.
		Used by the ADMF, available to any other configuration management solution.
	
	.EXAMPLE
		PS C:\> Get-Content .\objects.json | ConvertFrom-Json | Write-Output | Register-DMObject

		Imports all objects defined in objects.json.
	#>
	[CmdletBinding()]
	param (
		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Path,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$Name,

		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$ObjectClass,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		$Attributes,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$AttributesToResolve,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$AttributesIgnored,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[PSFramework.Utility.TypeTransformationAttribute([string])]
		[DomainManagement.TriBool]
		$Present = 'true',
		
		[string]
		$ContextName = '<Undefined>'
	)
	
	process {
		$identity = "CN=$Name,$Path"
		if ($ObjectClass -eq 'organizationalUnit') { $identity = "OU=$Name,$Path" }
		if (-not $Name) { $identity = $Path }
		$script:objects[$identity] = [PSCustomObject]@{
			PSTypeName          = 'DomainManagement.Object'
			Identity            = $identity
			Path                = $Path
			Name                = $Name
			ObjectClass         = $ObjectClass
			Attributes          = ($Attributes | ConvertTo-PSFHashtable)
			AttributesToResolve = $AttributesToResolve
			AttributesIgnored   = $AttributesIgnored
			Present             = $Present
			ContextName         = $ContextName
		}
	}
}