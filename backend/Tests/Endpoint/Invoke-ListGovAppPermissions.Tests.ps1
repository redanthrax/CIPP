BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $EndpointPath = Get-ChildItem -Path (Join-Path $RepoRoot 'Modules') -Recurse -Filter 'Invoke-ListGovAppPermissions.ps1' -File | Select-Object -First 1 -ExpandProperty FullName

    class HttpResponseContext {
        [object]$StatusCode
        [object]$Body
    }
    $Accelerators = [psobject].Assembly.GetType('System.Management.Automation.TypeAccelerators')
    if (-not $Accelerators::Get.ContainsKey('HttpStatusCode')) { $Accelerators::Add('HttpStatusCode', [System.Net.HttpStatusCode]) }

    function Get-CIPPGovAppId { }
    function Get-Tenants { param([switch]$IncludeErrors) }
    function Get-CippSamPermissions { param([switch]$ManifestOnly) }
    function New-GraphGetRequest { param($uri, $tenantid, $NoAuthCheck) }
    function New-GraphBulkRequest { param($Requests, $tenantid, $NoAuthCheck, $Version) }
    function Get-CippErrorStatusCode { param($ErrorRecord) [System.Net.HttpStatusCode]::InternalServerError }
    . $EndpointPath

    $script:Graph = '00000003-0000-0000-c000-000000000000'
    $script:Request = [pscustomobject]@{ Query = [pscustomobject]@{}; Headers = @{} }
}

Describe 'Invoke-ListGovAppPermissions' {
    BeforeEach {
        Mock Get-CIPPGovAppId { '0a0a0a0a-1111-2222-3333-444444444444' }
        Mock Get-Tenants {
            @(
                [pscustomobject]@{ customerId = 'gov-1'; defaultDomainName = 'gov.us'; displayName = 'Gov'; cloudEnvironment = 'USGovHigh' }
                [pscustomobject]@{ customerId = 'com-1'; defaultDomainName = 'com.com'; displayName = 'Com'; cloudEnvironment = 'Commercial' }
            )
        }
        Mock Get-CippSamPermissions {
            [pscustomobject]@{ Permissions = [pscustomobject]@{
                    $script:Graph                          = @{
                        applicationPermissions = @(@{ id = 'r1'; value = 'User.Read.All' }, @{ id = 'r2'; value = 'Group.Read.All' }, @{ id = 'r3'; value = 'CommercialOnly.Read.All' })
                        delegatedPermissions   = @(@{ id = '11111111-1111-1111-1111-111111111111'; value = 'Directory.Read.All' }, @{ id = '22222222-2222-2222-2222-222222222222'; value = 'Mail.Read' }, @{ id = '33333333-3333-3333-3333-333333333333'; value = 'NotInGov.Read' })
                    }
                    'aaaaaaaa-0000-0000-0000-000000000000' = @{ applicationPermissions = @(@{ id = 'x'; value = 'X.Read' }); delegatedPermissions = @() }
                    'fa3d9a0c-3fb0-42cc-9193-47c7ecd2edbd' = @{ applicationPermissions = @(); delegatedPermissions = @(@{ id = '44444444-4444-4444-4444-444444444444'; value = 'user_impersonation' }) }
                } }
        }
        Mock New-GraphGetRequest { [pscustomobject]@{ id = 'client-sp' } }
        Mock New-GraphBulkRequest {
            @(
                [pscustomobject]@{ id = 'roles'; status = 200; body = [pscustomobject]@{ value = @([pscustomobject]@{ resourceId = 'graph-sp'; appRoleId = 'gov-role-user' }) } }
                [pscustomobject]@{ id = 'grants'; status = 200; body = [pscustomobject]@{ value = @([pscustomobject]@{ resourceId = 'graph-sp'; scope = 'openid Directory.Read.All' }) } }
                [pscustomobject]@{ id = 'directoryRoles'; status = 200; body = [pscustomobject]@{ value = @([pscustomobject]@{ roleDefinitionId = '29232cdf-9323-42fd-ade2-1d097af3e4de' }) } }
                [pscustomobject]@{ id = $script:Graph; status = 200; body = [pscustomobject]@{
                        id = 'graph-sp'; displayName = 'Microsoft Graph'
                        appRoles = @([pscustomobject]@{ id = 'gov-role-user'; value = 'User.Read.All' }, [pscustomobject]@{ id = 'gov-role-group'; value = 'Group.Read.All' })
                        publishedPermissionScopes = @([pscustomobject]@{ value = 'Directory.Read.All' }, [pscustomobject]@{ value = 'Mail.Read' })
                    } }
                [pscustomobject]@{ id = 'aaaaaaaa-0000-0000-0000-000000000000'; status = 404; body = [pscustomobject]@{ error = 'not found' } }
            )
        }
    }

    It 'checks only government tenants and matches permissions by name, not by id' {
        $Response = Invoke-ListGovAppPermissions -Request $script:Request
        $Response.StatusCode | Should -Be ([System.Net.HttpStatusCode]::OK)
        $Rows = @($Response.Body)
        $Rows.Count | Should -Be 1
        $Rows[0].defaultDomainName | Should -Be 'gov.us'
        @($Rows[0].missingApplication.permission) | Should -Be @('Group.Read.All')
        @($Rows[0].missingDelegated.permission) | Should -Be @('Mail.Read')
        @($Rows[0].missingRoles) | Should -Be @('Compliance Administrator')
        @($Rows[0].notAvailableInCloud.permission) | Should -Be @('CommercialOnly.Read.All', 'NotInGov.Read')
        @($Rows[0].resourcesNotInTenant) | Should -Be @('aaaaaaaa-0000-0000-0000-000000000000')
        Should -Invoke New-GraphBulkRequest -Times 1 -ParameterFilter { $tenantid -eq 'gov-1' }
    }

    It 'leaves out Partner Center, which CIPP does not use for government tenants' {
        $null = Invoke-ListGovAppPermissions -Request $script:Request
        Should -Invoke New-GraphBulkRequest -Times 1 -ParameterFilter { -not @($Requests).Where({ $_.id -eq 'fa3d9a0c-3fb0-42cc-9193-47c7ecd2edbd' }) }
    }

    It 'reports a tenant it cannot read without failing the others' {
        Mock New-GraphGetRequest { throw 'AADSTS700016: application not found' }
        $Rows = @((Invoke-ListGovAppPermissions -Request $script:Request).Body)
        $Rows[0].error | Should -BeLike '*AADSTS700016*'
    }

    It 'refuses when the Azure Government app is not configured' {
        Mock Get-CIPPGovAppId { $null }
        (Invoke-ListGovAppPermissions -Request $script:Request).StatusCode | Should -Be ([System.Net.HttpStatusCode]::BadRequest)
        Should -Invoke Get-Tenants -Times 0
    }
}
