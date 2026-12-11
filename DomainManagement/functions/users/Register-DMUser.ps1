function Register-DMUser {
	<#
	.SYNOPSIS
		Registers a user definition into the configuration domains are compared to.
	
	.DESCRIPTION
		Registers a user definition into the configuration domains are compared to.
		This configuration is then compared to the configuration in AD when using Test-ADUser.

		Note: Many properties can be set up for string replacement at runtime.
		For example to insert the domain DN into the path, insert "%DomainDN%" (without the quotes) where the domain DN would be placed.
		Use Register-DMNameMapping to add additional values and the placeholder they will be inserted into.
		Use Get-DMNameMapping to retrieve a list of available mappings.
		This can be used to use the same content configuration across multiple environments, accounting for local naming differences.

	.PARAMETER Sid
		The SecurityIdentifier of the user.
		Overrides searching the matching AD object by SamAccountName.
		Use for searching for builtin / default user.
		Subject to string insertion.
	
	.PARAMETER SamAccountName
		SamAccountName of the user to manage.
		Subject to string insertion.

	.PARAMETER Name
		Name of the user to manage.
		Subject to string insertion.
	
	.PARAMETER GivenName
		Given Name of the user to manage.
		Subject to string insertion.
	
	.PARAMETER Surname
		Surname (Family Name) of the user to manage.
		Subject to string insertion.
	
	.PARAMETER Description
		Description of the user account.
		This is required and should describe the purpose / use of the account.
		Subject to string insertion.
	
	.PARAMETER PasswordNeverExpires
		Whether the password should never expire.
		By default it WILL expire.
	
	.PARAMETER UserPrincipalName
		The user principal name the account should have.
		Subject to string insertion.
	
	.PARAMETER Path
		The organizational unit the user should be placed in.
		Subject to string insertion.

	.PARAMETER Attributes
		Additional attributes that should be applied to the user.
		Can be any attribute available to users, but some data types may not work out as intended.
		NOT Subject to string insertion.

	.PARAMETER AttributesResolved
		Additional attributes that should be applied to the user.
		Can be any attribute available to users, but some data types may not work out as intended.
		Subject to string insertion.

	.PARAMETER AttributesIgnored
		Attributes that new objects may be deployed with (if specified), but that will not be tested for on existing objects.

	.PARAMETER Enabled
		Whether the user object should be enabled or disabled.
		The option 'CreateDisabled' creates the user in a disabled state, but treats it as 'Undefined' for existing users.
		Defaults to: Undefined

	.PARAMETER Optional
		By default, all defined user accounts must exist.
		By setting a user account optional, it will be tolerated if it exists, but not created if it does not.
	
	.PARAMETER OldNames
		Previous names the user object had.
		Will trigger a rename if a user is found under one of the old names but not the current one.
		Subject to string insertion.

	.PARAMETER AcceptedNames
		Alternative, acceptable names.
		Use to prevent renaming the user only in case the name is among this list (or the configured main name).
		For example, when supporting localized names.
		Subject to string insertion.

	.PARAMETER AcceptedSamAccountNames
		Alternative, acceptable SamAccountNames.
		Use to prevent renaming the user only in case the SamAccountName is among this list (or the configured main SamAccountName).
		For example, when supporting localized SamAccountNames.
		Subject to string insertion.
	
	.PARAMETER Present
		Whether the user should be present.
		This can be used to trigger deletion of a managed account.
        When set to 'Undefined', this will act exactly as if -Optional were set to $true

	.PARAMETER ContextName
		The name of the context defining the setting.
		This allows determining the configuration set that provided this setting.
		Used by the ADMF, available to any other configuration management solution.
	
	.EXAMPLE
		PS C:\> Get-Content .\users.json | ConvertFrom-Json | Write-Output | Register-DMUser

		Reads a json configuration file containing a list of objects with appropriate properties to import them as user configuration.
	#>
	[CmdletBinding()]
	param (
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$Sid,

		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$SamAccountName,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$Name,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$GivenName,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$Surname,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$Description,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[switch]
		$PasswordNeverExpires,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[AllowEmptyString()]
		[string]
		$UserPrincipalName,
		
		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Path,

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
		[ValidateSet('Undefined', 'True', 'False', 'CreateDisabled')]
		[string]
		$Enabled = 'Undefined',

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[bool]
		$Optional,
		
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
		[PSFramework.Utility.TypeTransformationAttribute([string])]
		[DomainManagement.TriBool]
		$Present = 'true',
		
		[string]
		$ContextName = '<Undefined>'
	)
	
	process {
		
		$userHash = @{
			PSTypeName              = 'DomainManagement.User'
			SID                     = $Sid
			SamAccountName          = $SamAccountName
			Name                    = $Name
			GivenName               = $GivenName
			Surname                 = $Surname
			Description             = $null
			PasswordNeverExpires    = $PasswordNeverExpires.ToBool()
			UserPrincipalName       = $UserPrincipalName
			Path                    = $Path
			Attributes              = $Attributes
			AttributesResolved      = $AttributesResolved
			AttributesIgnored       = $AttributesIgnored
			Enabled                 = $Enabled
			Optional                = $Optional
			AcceptedNames           = $AcceptedNames
			AcceptedSamAccountNames = $AcceptedSamAccountNames
			OldNames                = $OldNames
			Present                 = $Present
			ContextName             = $ContextName
		}
		if ($Description) {
			$userHash['Description'] = $Description
		}
		if (-not $Name) {
			$userHash['Name'] = $SamAccountName
		}
		$script:users[$SamAccountName] = [PSCustomObject]$userHash
	}
}
