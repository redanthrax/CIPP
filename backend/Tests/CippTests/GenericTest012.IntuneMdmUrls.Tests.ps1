BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTestData { [CmdletBinding()] param($TenantFilter, $Type) }
    function Get-CIPPTenantRequestCloud { [CmdletBinding()] param($TenantFilter) }
    function Add-CippTestResult { [CmdletBinding()] param($TenantFilter, $TestId, $TestType, $Status, $ResultMarkdown, $Risk, $Name, $UserImpact, $ImplementationEffort, $Category) }
    function Get-CippException { [CmdletBinding()] param($Exception) @{ NormalizedError = $Exception.Exception.Message } }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $sev, $LogData) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-CIPPCloudEndpoint.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPTests/Public/Tests/GenericTests/Devices/Invoke-CippTestGenericTest012.ps1')

    $script:Commercial = [pscustomobject]@{
        discoveryUrl  = 'https://enrollment.manage.microsoft.com/enrollmentserver/discovery.svc'
        termsOfUseUrl = 'https://portal.manage.microsoft.com/TermsofUse.aspx'
        complianceUrl = 'https://portal.manage.microsoft.com/?portalAction=Compliance'
    }
    $script:Gov = [pscustomobject]@{
        discoveryUrl  = 'https://enrollment.manage.microsoft.us/enrollmentserver/discovery.svc'
        termsOfUseUrl = 'https://portal.manage.microsoft.us/TermsofUse.aspx'
        complianceUrl = 'https://portal.manage.microsoft.us/?portalAction=Compliance'
    }
}

Describe 'GenericTest012 - Intune enrollment URLs' {
    BeforeEach {
        Mock Add-CippTestResult { }
        Mock Get-CIPPTestData { $script:Policy } -ParameterFilter { $Type -eq 'MobileDeviceManagementPolicies' }
    }

    It 'skips a commercial tenant without reading the policy' {
        Mock Get-CIPPTenantRequestCloud { 'Commercial' }

        Invoke-CippTestGenericTest012 -Tenant 'contoso.com'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like '*only to GCC High and DoD*' }
        Should -Invoke Get-CIPPTestData -Times 0 -Exactly
    }

    It 'fails a <Cloud> tenant whose URLs point to commercial Intune' -ForEach @(
        @{ Cloud = 'USGovHigh' }
        @{ Cloud = 'USGovDoD' }
    ) {
        Mock Get-CIPPTenantRequestCloud { $Cloud }
        $script:Policy = $script:Commercial

        Invoke-CippTestGenericTest012 -Tenant 'gov.onmicrosoft.us'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter {
            $Status -eq 'Failed' -and $TestId -eq 'GenericTest012' -and
            $ResultMarkdown -like '*| Discovery URL | https://enrollment.manage.microsoft.com/enrollmentserver/discovery.svc | https://enrollment.manage.microsoft.us/enrollmentserver/discovery.svc | ❌ |*'
        }
    }

    It 'passes a GCC High tenant whose URLs point to government Intune' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $script:Policy = $script:Gov

        Invoke-CippTestGenericTest012 -Tenant 'gov.onmicrosoft.us'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Passed' -and $ResultMarkdown -notlike '*❌*' }
    }

    It 'fails a GCC High tenant with only one commercial URL left' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $script:Policy = [pscustomobject]@{ discoveryUrl = $script:Gov.discoveryUrl; termsOfUseUrl = $script:Commercial.termsOfUseUrl; complianceUrl = $script:Gov.complianceUrl }

        Invoke-CippTestGenericTest012 -Tenant 'gov.onmicrosoft.us'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*| Terms of use URL |*❌ |*' }
    }

    It 'fails a GCC High tenant with empty URLs' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $script:Policy = [pscustomobject]@{ discoveryUrl = $null; termsOfUseUrl = $null; complianceUrl = $null }

        Invoke-CippTestGenericTest012 -Tenant 'gov.onmicrosoft.us'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Failed' -and $ResultMarkdown -like '*| Discovery URL | (empty) |*' }
    }

    It 'skips a GCC High tenant with no cached Intune settings' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $script:Policy = $null

        Invoke-CippTestGenericTest012 -Tenant 'gov.onmicrosoft.us'

        Should -Invoke Add-CippTestResult -Times 1 -Exactly -ParameterFilter { $Status -eq 'Skipped' -and $ResultMarkdown -like '*No Intune enrollment settings*' }
    }
}
