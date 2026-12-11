function Register-DMGroup {
	<#
	.SYNOPSIS
		Registers an active directory group.
	
	.DESCRIPTION
		Registers an active directory group.
		This group will be maintained as configured during Invoke-DMGroup.

	.PARAMETER Sid
		The SecurityIdentifier of the group.
		Overrides searching the matching AD object by SamAccountName.
		Use for searching for builtin / default groups.
		Subject to string insertion.
	
	.PARAMETER Name
		The name of the group.
		Subject to string insertion.

	.PARAMETER SamAccountName
		The SamAccountName of the group.
		Defaults to the Name if not otherwise specified.
		Subject to string insertion.
	
	.PARAMETER Path
		Path (distinguishedName) of the OU to place the group in.
		Subject to string insertion.
	
	.PARAMETER Description
		Description of the group.
		Subject to string insertion.
	
	.PARAMETER Scope
		The scope of the group.
		Use DomainLocal for groups that grant direct permissions and Global for role groups.

	.PARAMETER Category
		Whether the group should be a security group or a distribution group.
		Defaults to security.

	.PARAMETER Attributes
		Additional attributes that should be applied to the group.
		Can be any attribute available to groups, but some data types may not work out as intended.
		NOT Subject to string insertion.

	.PARAMETER AttributesResolved
		Additional attributes that should be applied to the group.
		Can be any attribute available to groups, but some data types may not work out as intended.
		Subject to string insertion.

	.PARAMETER AttributesIgnored
		Attributes that new objects may be deployed with (if specified), but that will not be tested for on existing objects.

	.PARAMETER OldNames
		Previous Sam Account Names the group used to have.
		By specifying this name, groups will be renamed if still using an old name.
		Conflicts may require manual resolving.

	.PARAMETER AcceptedNames
		Alternative, acceptable names.
		Use to prevent renaming the group only in case the name is among this list (or the configured main name).
		For example, when supporting localized names.
		Subject to string insertion.

	.PARAMETER AcceptedSamAccountNames
		Alternative, acceptable SamAccountNames.
		Use to prevent renaming the group only in case the SamAccountName is among this list (or the configured main SamAccountName).
		For example, when supporting localized SamAccountNames.
		Subject to string insertion.
	
	.PARAMETER Present
		Whether the group should exist.
		Defaults to $true
		Set to $false for explicitly deleting groups, rather than creating them.

	.PARAMETER Optional
		Group is tolerated if it exists, but will not be created if not.

	.PARAMETER ContextName
		The name of the context defining the setting.
		This allows determining the configuration set that provided this setting.
		Used by the ADMF, available to any other configuration management solution.
	
	.EXAMPLE
		PS C:\> Get-Content .\groups.json | ConvertFrom-Json | Write-Output | Register-DMGroup

		Reads a json configuration file containing a list of objects with appropriate properties to import them as group configuration.
	#>
	
	[CmdletBinding()]
	param (
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$Sid,

		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Name,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$SamAccountName,

		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Path,

		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Description,

		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[ValidateSet('DomainLocal', 'Global', 'Universal')]
		[string]
		$Scope,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[ValidateSet('Security', 'Distribution')]
		[string]
		$Category = 'Security',

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[hashtable]
		$Attributes,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[hashtable]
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
		[string[]]
		$AcceptedSamAccountNames = @(),

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[bool]
		$Present = $true,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[bool]
		$Optional,

		[string]
		$ContextName = '<Undefined>'
	)
	
	process {
		$script:groups[$Name] = [PSCustomObject]@{
			PSTypeName              = 'DomainManagement.Group'
			SID                     = $Sid
			Name                    = $Name
			SamAccountName          = $(if ($SamAccountName) { $SamAccountName } else { $Name })
			Path                    = $Path
			Description             = $Description
			Scope                   = $Scope
			Category                = $Category
			Attributes              = $Attributes
			AttributesResolved      = $AttributesResolved
			AttributesIgnored       = $AttributesIgnored
			OldNames                = $OldNames
			AcceptedNames           = $AcceptedNames
			AcceptedSamAccountNames = $AcceptedSamAccountNames
			Present                 = $Present
			Optional                = $Optional
			ContextName             = $ContextName
		}
	}
}
