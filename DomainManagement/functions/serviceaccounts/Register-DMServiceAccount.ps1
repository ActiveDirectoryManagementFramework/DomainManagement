function Register-DMServiceAccount {
	<#
	.SYNOPSIS
		Register a Group Managed Service Account as a desired state object.
	
	.DESCRIPTION
		Register a Group Managed Service Account as a desired state object.
		This will then be tested for during Test-DMServiceAccount and ensured during Invoke-DMServiceAccount.
	
	.PARAMETER Name
		Name of the Service Account.
		This must be a legal name, 15 characters or less (no trailing $ needed).
		By default, the SamAccountName will be automatically calculated based off this setting (by appending a $).
		Supports string resolution.

	.PARAMETER SamAccountName
		The SamAccountName of the Service Account.
		This must be a legal name, 15 characters or less (no trailing $ needed).
		Defaults to "Name" if not specified.
		Supports string resolution.
	
	.PARAMETER DNSHostName
		The DNSHostName of the gMSA.
		Supports string resolution.
	
	.PARAMETER Description
		Describe what the gMSA is supposed to be used for.
		Supports string resolution.
	
	.PARAMETER Path
		The path where to place the gMSA.
		Supports string resolution.
	
	.PARAMETER ServicePrincipalName
		Any service principal names to add to the gMSA.
		Supports string resolution.
	
	.PARAMETER DisplayName
		A custom DisplayName for the gMSA.
		Note, this setting will be ignored in the default dsa.msc console!
		It only affects other applications that might be gMSA aware and support it.
		Supports string resolution.
	
	.PARAMETER ObjectCategory
		Only thus designated principals are allowed to retrieve the password to the gMSA.
		Using this you can grant access to any members of given Object Categories.
	
	.PARAMETER ComputerName
		Only thus designated principals are allowed to retrieve the password to the gMSA.
		Using this you can grant access to an explicit list of computer accounts.
		A missing computer will cause a warning, but not otherwise fail the process.
		Supports string resolution.
	
	.PARAMETER ComputerNameOptional
		Only thus designated principals are allowed to retrieve the password to the gMSA.
		Using this you can grant access to an explicit list of computer accounts.
		A missing computer will be logged but not otherwise noted.
		Supports string resolution.

	.PARAMETER GroupName
		Only thus designated principals are allowed to retrieve the password to the gMSA.
		Using this you can grant access to an explicit list of ActiveDirectory groups.
		Supports string resolution.

    .PARAMETER KerberosEncryptionType
        The supported Kerberos encryption types.
        Can be any combination of 'AES128', 'AES256', 'DES', 'RC4'
        Default: 'AES128','AES256'
	
	.PARAMETER Enabled
		Whether the account should be enabled or disabled.
		By default, this is 'Undefined', causing the workflow to ignore its enablement state.
	
	.PARAMETER Present
		Whether the account should exist or not.
		By default, it should.
		Set this to $false in order to explicitly delete an existing gMSA.
        Set this to 'Undefined' to neither create nor delete it, in which case it will only modify properties if the service account exists.
	
	.PARAMETER Attributes
		Offer additional attributes to define.
		This can be either a hashtable or an object and can contain any writeable properties a gMSA can have in your organization.

	.PARAMETER AttributesResolved
		Offer additional attributes to define.
		This can be either a hashtable or an object and can contain any writeable properties a gMSA can have in your organization.
		Supports string resolution.

	.PARAMETER AttributesIgnored
		Attributes to ignore.
		The attributes specified by name will be ignored for update tests.
		Mandatory attributes must still be specified in configuration, and all attributes configured - ignored or not - will be applied during object creation.
		This setting merely excludes the attribute from being flagged on an already existing service account.

    .PARAMETER OldNames
        A list of previous names the gMSA held.
        This causes the ADMF to trigger rename actions.

	.PARAMETER AcceptedNames
		Alternative, acceptable names.
		Use to prevent renaming the gMSA only in case the name is among this list (or the configured main name).
		For example, when supporting localized names.
		Subject to string insertion.

	.PARAMETER AcceptedSamAccountNames
		Alternative, acceptable SamAccountNames.
		Use to prevent renaming the gMSA only in case the SamAccountName is among this list (or the configured main SamAccountName).
		For example, when supporting localized SamAccountNames.
		Subject to string insertion.

	.PARAMETER ContextName
		The name of the context defining the setting.
		This allows determining the configuration set that provided this setting.
		Used by the ADMF, available to any other configuration management solution.
	
	.EXAMPLE
		PS C:\> Get-Content .\serviceaccounts.json | ConvertFrom-Json | Write-Output | Register-DMServiceAccount
	
		Load up all settings defined in serviceaccounts.json
#>
	[CmdletBinding()]
	param (
		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Name,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$SamAccountName,
		
		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$DNSHostName,
		
		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Description,
		
		[Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
		[string]
		$Path,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$ServicePrincipalName = @(),
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string]
		$DisplayName,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$ObjectCategory,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$ComputerName,
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$ComputerNameOptional,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[string[]]
		$GroupName,

		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[ValidateSet('AES128', 'AES256', 'DES', 'RC4')]
		[string[]]
		$KerberosEncryptionType = @('AES128', 'AES256'),
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[PSFramework.Utility.TypeTransformationAttribute([string])]
		[DomainManagement.TriBool]
		$Enabled = 'Undefined',
		
		[Parameter(ValueFromPipelineByPropertyName = $true)]
		[PSFramework.Utility.TypeTransformationAttribute([string])]
		[DomainManagement.TriBool]
		$Present = 'true',
		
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
		[string[]]
		$AcceptedSamAccountNames = @(),
		
		[string]
		$ContextName = '<Undefined>'
	)
	
	process {
		$script:serviceAccounts[$Name] = [PSCustomObject]@{
			PSTypeName              = 'DomainManagement.Configuration.ServiceAccount'
			Name                    = $Name
			SamAccountName          = $(if ($SamAccountName) { $SamAccountName } else { $Name })
			DNSHostName             = $DNSHostName
			Description             = $Description
			Path                    = $Path
			ServicePrincipalName    = $ServicePrincipalName
			DisplayName             = $DisplayName
			ObjectCategory          = $ObjectCategory
			ComputerName            = $ComputerName
			ComputerNameOptional    = $ComputerNameOptional
			GroupName               = $GroupName
			KerberosEncryptionType  = $KerberosEncryptionType
			Enabled                 = $Enabled
			Present                 = $Present
			Attributes              = $Attributes | ConvertTo-PSFHashtable
			AttributesResolved      = $AttributesResolved | ConvertTo-PSFHashtable
			AttributesIgnored       = $AttributesIgnored
			OldNames                = $OldNames
			AcceptedNames           = $AcceptedNames
			AcceptedSamAccountNames = $AcceptedSamAccountNames
			ContextName             = $ContextName
		}
	}
}