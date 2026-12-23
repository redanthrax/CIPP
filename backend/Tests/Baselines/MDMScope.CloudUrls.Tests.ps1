BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))

    function Get-CIPPTenantRequestCloud { [CmdletBinding()] param($TenantFilter) }
    function Get-CIPPBaselineCacheRows { [CmdletBinding()] param($TenantFilter, $Type) }
    function New-GraphPostRequest { [CmdletBinding()] param($tenantid, $uri, $type, $body, $asApp, $AddedHeaders, $ContentType) }
    function New-GraphGetRequest { [CmdletBinding()] param($uri, $tenantid, $asApp) }
    function Write-LogMessage { [CmdletBinding()] param($API, $tenant, $message, $Sev, $LogData) }

    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/GraphHelper/Get-CIPPCloudEndpoint.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/PrepareHooks/Get-CIPPBaselineMDMScopeState.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPBaselines/Public/Executors/Invoke-CIPPBaselineMDMScope.ps1')

    $script:Item = [pscustomobject]@{ Variables = [pscustomobject]@{ appliesTo = 'all' } }
}

Describe 'MDMScope baseline uses the tenant cloud''s Intune URLs' {
    It 'expects <Suffix> URLs for a <Cloud> tenant' -ForEach @(
        @{ Cloud = 'Commercial'; Suffix = 'manage.microsoft.com' }
        @{ Cloud = 'USGovHigh'; Suffix = 'manage.microsoft.us' }
        @{ Cloud = 'USGovDoD'; Suffix = 'manage.microsoft.us' }
    ) {
        Mock Get-CIPPTenantRequestCloud { $Cloud }
        Mock Get-CIPPBaselineCacheRows { [pscustomobject]@{ appliesTo = 'all'; discoveryUrl = 'x'; termsOfUseUrl = 'x'; complianceUrl = 'x' } }

        $State = Get-CIPPBaselineMDMScopeState -Item $script:Item -TenantFilter 'tenant.example'

        $State.Expected.discoveryUrl | Should -Be "https://enrollment.$Suffix/enrollmentserver/discovery.svc"
        $State.Expected.termsOfUseUrl | Should -Be "https://portal.$Suffix/TermsofUse.aspx"
        $State.Expected.complianceUrl | Should -Be "https://portal.$Suffix/?portalAction=Compliance"
    }

    It 'writes <Suffix> URLs when remediating a <Cloud> tenant' -ForEach @(
        @{ Cloud = 'Commercial'; Suffix = 'manage.microsoft.com' }
        @{ Cloud = 'USGovHigh'; Suffix = 'manage.microsoft.us' }
    ) {
        Mock Get-CIPPTenantRequestCloud { $Cloud }
        $script:Bodies = [System.Collections.Generic.List[string]]::new()
        Mock New-GraphPostRequest { $script:Bodies.Add([string]$body) }

        Invoke-CIPPBaselineMDMScope -Remediate ([pscustomobject]@{ appliesTo = 'all' }) -TenantFilter 'tenant.example'

        $UrlBody = $script:Bodies[0] | ConvertFrom-Json
        $UrlBody.discoveryUrl | Should -Be "https://enrollment.$Suffix/enrollmentserver/discovery.svc"
        $UrlBody.termsOfUseUrl | Should -Be "https://portal.$Suffix/TermsofUse.aspx"
        $UrlBody.complianceUrl | Should -Be "https://portal.$Suffix/?portalAction=Compliance"
    }
}
