BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Write-LogMessage { param($API, $tenant, $message, $sev) }
    function New-GraphBulkRequest { param($Requests, $tenantid) }
    function Add-CIPPDbItem { param($TenantFilter, $Type, $Data, [switch]$AddCount) }
    function Test-CIPPCloudFeatureSupport { param($TenantFilter, $Type, $Name) }
    . (Join-Path $RepoRoot 'Modules/CIPPDB/Public/DBCache/Set-CIPPDBCacheSettings.ps1')
}

Describe 'Set-CIPPDBCacheSettings' {
    BeforeEach {
        Mock Write-LogMessage {}
        Mock Add-CIPPDbItem {}
        Mock New-GraphBulkRequest {
            foreach ($Request in $Requests) { [pscustomobject]@{ id = $Request.id; status = 200; body = [pscustomobject]@{ value = @([pscustomobject]@{ id = 'x' }) } } }
        }
    }

    It 'reads and caches all three settings for a tenant whose cloud has the admin endpoints' {
        Mock Test-CIPPCloudFeatureSupport { $true }
        Set-CIPPDBCacheSettings -TenantFilter 'contoso.com'

        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { (@($Requests.id) -join ',') -eq 'settings,appsAndServices,formsSettings' }
        foreach ($Expected in 'Settings', 'AppsAndServices', 'FormsSettings') {
            Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq $Expected }
        }
    }

    It 'reads only the directory settings, with no warning, for a tenant whose cloud lacks them' {
        Mock Test-CIPPCloudFeatureSupport { $false }
        Set-CIPPDBCacheSettings -TenantFilter 'gov.us'

        Should -Invoke New-GraphBulkRequest -Times 1 -Exactly -ParameterFilter { (@($Requests.id) -join ',') -eq 'settings' }
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly
        Should -Invoke Add-CIPPDbItem -Times 1 -Exactly -ParameterFilter { $Type -eq 'Settings' }
        Should -Invoke Write-LogMessage -Times 0 -Exactly -ParameterFilter { $sev -eq 'Warning' }
    }
}
