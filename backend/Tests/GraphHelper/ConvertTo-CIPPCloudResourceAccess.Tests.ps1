BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CIPPTenantRequestCloud { param($TenantFilter) }
    function New-GraphGETRequest { param($uri, $tenantid, $NoAuthCheck) }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/ConvertTo-CIPPCloudResourceAccess.ps1')

    $script:SavedRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $TestDrive
    New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Config') -Force | Out-Null
    '[{"id":"com-role","value":"Policy.ReadWrite.ConsentRequest"},{"id":"com-scope","value":"Policy.Read.All"},{"id":"gone-role","value":"Gone.Permission"}]' | Set-Content -Path (Join-Path $TestDrive 'Config/PermissionsTranslator.json')
    $script:Access = @(
        [pscustomobject]@{ resourceAppId = 'graph'; resourceAccess = @(
                [pscustomobject]@{ id = 'com-role'; type = 'Role' }
                [pscustomobject]@{ id = 'same-role'; type = 'Role' }
                [pscustomobject]@{ id = 'com-scope'; type = 'Scope' }
                [pscustomobject]@{ id = 'gone-role'; type = 'Role' }
            )
        }
        [pscustomobject]@{ resourceAppId = 'unknown-api'; resourceAccess = @([pscustomobject]@{ id = 'other-role'; type = 'Role' }) }
    )
}

AfterAll { $env:CIPPRootPath = $script:SavedRoot }

Describe 'ConvertTo-CIPPCloudResourceAccess' {
    BeforeEach {
        Mock New-GraphGETRequest {
            if ($uri -like "*servicePrincipals(appId='graph')*") {
                $Scopes = @([pscustomobject]@{ id = 'gov-scope'; value = 'Policy.Read.All' })
                $SP = [pscustomobject]@{
                    displayName = 'Microsoft Graph'
                    appRoles    = @([pscustomobject]@{ id = 'gov-role'; value = 'Policy.ReadWrite.ConsentRequest' }, [pscustomobject]@{ id = 'same-role'; value = 'User.Read.All' })
                }
                # Graph beta lists delegated permissions only as publishedPermissionScopes.
                $SP | Add-Member -NotePropertyName ($uri -like '*/beta/*' ? 'publishedPermissionScopes' : 'oauth2PermissionScopes') -NotePropertyValue $Scopes
                return $SP
            }
            throw 'Resource not found'
        }
    }

    It 'returns nothing for a commercial tenant without reading the tenant' {
        Mock Get-CIPPTenantRequestCloud { 'Commercial' }
        ConvertTo-CIPPCloudResourceAccess -RequiredResourceAccess $script:Access -TenantFilter 'contoso.com' | Should -BeNullOrEmpty
        Should -Invoke New-GraphGETRequest -Times 0 -Exactly
    }

    It 'maps roles and scopes by name, keeps valid ids and reports what the cloud lacks' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $Result = ConvertTo-CIPPCloudResourceAccess -RequiredResourceAccess $script:Access -TenantFilter 'gov.us'

        $Graph = $Result.RequiredResourceAccess.Where({ $_.resourceAppId -eq 'graph' })[0]
        @($Graph.resourceAccess.Where({ $_.type -eq 'Role' }).id) | Should -Be @('gov-role', 'same-role')
        @($Graph.resourceAccess.Where({ $_.type -eq 'Scope' }).id) | Should -Be @('gov-scope')
        $Result.Missing.Name | Should -Be 'Gone.Permission'
        $Result.Missing.Resource | Should -Be 'Microsoft Graph'
        $Result.CloudEnvironment | Should -Be 'USGovHigh'
    }

    It 'keeps the ids of a resource the tenant has no service principal for' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $Result = ConvertTo-CIPPCloudResourceAccess -RequiredResourceAccess $script:Access -TenantFilter 'gov.us'
        $Result.RequiredResourceAccess.Where({ $_.resourceAppId -eq 'unknown-api' })[0].resourceAccess.id | Should -Be 'other-role'
    }

    It 'returns nothing when there is nothing to map' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        ConvertTo-CIPPCloudResourceAccess -RequiredResourceAccess $null -TenantFilter 'gov.us' | Should -BeNullOrEmpty
        Should -Invoke Get-CIPPTenantRequestCloud -Times 0 -Exactly
    }
}
