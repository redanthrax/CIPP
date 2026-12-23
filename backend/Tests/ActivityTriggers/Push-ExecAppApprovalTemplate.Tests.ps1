BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTable { param($TableName) @{ TableName = $TableName } }
    function Get-CIPPAzDataTableEntity { param($TableName, $Filter) }
    function ConvertTo-CIPPODataFilterValue { param($Value) $Value }
    function New-GraphGETRequest { param($uri, $tenantid) }
    function New-GraphPostRequest { param($uri, $type, $tenantid, $body) }
    function Write-LogMessage { param($message, $tenant, $API, $sev, $LogData) }
    function Add-CIPPDelegatedPermission { param($RequiredResourceAccess, $ApplicationId, $Tenantfilter) }
    function Add-CIPPApplicationPermission { param($RequiredResourceAccess, $ApplicationId, $Tenantfilter) }
    function ConvertTo-CIPPCloudResourceAccess { param($RequiredResourceAccess, $TenantFilter) }

    . (Join-Path $RepoRoot 'Modules/CIPPActivityTriggers/Public/Entrypoints/Activity Triggers/Push-ExecAppApprovalTemplate.ps1')
}

Describe 'Push-ExecAppApprovalTemplate application manifest' {
    It 'does not send the app list sign-in activity columns to Graph' {
        $Template = @{
            AppType             = 'ApplicationManifest'
            AppName             = 'Contoso App'
            ApplicationManifest = @{
                displayName                  = 'Contoso App'
                signInAudience               = 'AzureADMyOrg'
                signInActivity               = 'Active'
                lastSignInDateTime           = '2026-11-24T18:55:09.624Z'
                daysSinceLastSignIn          = 1
                lastCredentialSignInDateTime = '2026-11-24T18:55:09.624Z'
                unusedCredentialCount        = 0
                credentialUse                = 'All used in 90 days'
            }
        }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 't1'; JSON = ($Template | ConvertTo-Json -Depth 10) } }
        Mock New-GraphGETRequest { @() }
        Mock New-GraphPostRequest { [pscustomobject]@{ appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' } }
        Mock Write-LogMessage {}

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1' }

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            if ($uri -notlike '*/applications') { return $false }
            $script:Sent = $body | ConvertFrom-Json
            $true
        }
        @($script:Sent.PSObject.Properties.Name | Sort-Object) | Should -Be @('displayName', 'signInAudience')
    }

    It 'tags the new service principal so it is listed under Enterprise applications' {
        $Template = @{ AppType = 'ApplicationManifest'; AppName = 'Contoso App'; ApplicationManifest = @{ displayName = 'Contoso App' } }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 't1'; JSON = ($Template | ConvertTo-Json -Depth 10) } }
        Mock New-GraphGETRequest { @() }
        Mock New-GraphPostRequest { [pscustomobject]@{ appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed' } }
        Mock Write-LogMessage {}

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'a.com'; templateId = 't1' }

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter {
            $uri -like '*/servicePrincipals' -and $body -match '"tags":\s*\[\s*"WindowsAzureActiveDirectoryIntegratedApp"\s*\]'
        }
    }

    It 'creates the app with the government ids and grants with the saved ids for a government tenant' {
        $Saved = @(@{ resourceAppId = 'graph'; resourceAccess = @(@{ id = 'com-role'; type = 'Role' }) })
        $Template = @{ AppType = 'ApplicationManifest'; AppName = 'Contoso App'; ApplicationManifest = @{ displayName = 'Contoso App'; requiredResourceAccess = $Saved } }
        Mock Get-CIPPAzDataTableEntity { [pscustomobject]@{ RowKey = 't1'; JSON = ($Template | ConvertTo-Json -Depth 10) } }
        Mock ConvertTo-CIPPCloudResourceAccess { [pscustomobject]@{ CloudEnvironment = 'USGovHigh'; Missing = @(); RequiredResourceAccess = @([pscustomobject]@{ resourceAppId = 'graph'; resourceAccess = @([pscustomobject]@{ id = 'gov-role'; type = 'Role' }) }) } }
        Mock New-GraphGETRequest { @() }
        Mock New-GraphPostRequest { [pscustomobject]@{ appId = 'a4be0e36-68b4-488f-a2ea-374f4ff009ed'; requiredResourceAccess = @([pscustomobject]@{ resourceAppId = 'graph'; resourceAccess = @([pscustomobject]@{ id = 'gov-role'; type = 'Role' }) }) } }
        Mock Write-LogMessage {}
        Mock Add-CIPPApplicationPermission {}
        Mock Add-CIPPDelegatedPermission {}

        Push-ExecAppApprovalTemplate -Item @{ Tenant = 'gov.us'; templateId = 't1' }

        Should -Invoke New-GraphPostRequest -Times 1 -Exactly -ParameterFilter { $uri -like '*/applications' -and ($body | ConvertFrom-Json).requiredResourceAccess -is [array] -and $body -match '"gov-role"' -and $body -notmatch '"com-role"' }
        Should -Invoke Add-CIPPApplicationPermission -Times 1 -Exactly -ParameterFilter { @($RequiredResourceAccess.resourceAccess.id) -contains 'com-role' }
        Should -Invoke Add-CIPPDelegatedPermission -Times 1 -Exactly -ParameterFilter { @($RequiredResourceAccess.resourceAccess.id) -contains 'com-role' }
    }
}
