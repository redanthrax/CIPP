BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTenantRequestCloud { [CmdletBinding()] param($TenantFilter) }
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid) }
    function New-GraphPOSTRequest { [CmdletBinding()] param($uri, $tenantid, $body, $scope) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $Sev, $LogData) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = "$Exception" } }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-CIPPCloudEndpoint.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Enable-CIPPMDEConnector.ps1')
}

Describe 'Enable-CIPPMDEConnector cloud routing' {
    BeforeEach {
        $script:Posted = [System.Collections.Generic.List[string]]::new()
        $script:State = 'notSetUp'
        Mock New-GraphGetRequest { [pscustomobject]@{ partnerState = $script:State; countryLetterCode = 'US' } }
        Mock New-GraphPOSTRequest { $script:Posted.Add($uri); $script:State = 'available' }
        Mock Write-LogMessage { }
    }

    It 'provisions a GCC High tenant through the GCC High portal host only' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }

        $Result = Enable-CIPPMDEConnector -TenantFilter 'gov.onmicrosoft.us' 6>$null

        $script:Posted | Should -Be @('https://mde-rsp-apiportal-ff-usgv.securitycenter.windows.us/api/cloud/portal/onboarding/intune/provision')
        $Result.Success | Should -BeTrue
        Should -Invoke New-GraphGetRequest -Times 0 -Exactly -ParameterFilter { $uri -like '*/organization' }
    }

    It 'refuses a DoD tenant as bad input without sending a provisioning request' {
        Mock Get-CIPPTenantRequestCloud { 'USGovDoD' }

        { Enable-CIPPMDEConnector -TenantFilter 'dod.onmicrosoft.us' 6>$null } | Should -Throw -ExceptionType ([System.ArgumentException]) -ExpectedMessage '*USGovDoD*'
        $script:Posted.Count | Should -Be 0
    }

    It 'still starts a commercial tenant on its regional hosts' {
        Mock Get-CIPPTenantRequestCloud { 'Commercial' }

        $null = Enable-CIPPMDEConnector -TenantFilter 'contoso.com' 6>$null

        $script:Posted[0] | Should -Be 'https://mde-rsp-apiportal-prd-eus.securitycenter.windows.com/api/cloud/portal/onboarding/intune/provision'
    }

    It 'does nothing when the connector is already available' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $script:State = 'available'

        $Result = Enable-CIPPMDEConnector -TenantFilter 'gov.onmicrosoft.us' 6>$null

        $Result.AlreadyDone | Should -BeTrue
        $script:Posted.Count | Should -Be 0
    }
}
