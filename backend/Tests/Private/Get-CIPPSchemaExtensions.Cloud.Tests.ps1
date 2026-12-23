BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    function Get-CippTable { param($tablename) @{ Context = 'stub' } }
    function Get-CIPPAzDataTableEntity { param($Context, $Filter) }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Remove-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function New-GraphGetRequest { param($uri, $tenantid, $NoAuthCheck, $AsApp) }
    function New-GraphPOSTRequest { param($type, $Uri, $Body, $tenantid, $NoAuthCheck, $AsApp) }
    function Write-LogMessage { param($headers, $message, $API, $Sev, $LogData) }
    function Get-CIPPTenantRequestCloud { param($TenantFilter) }
    function Get-CIPPPartnerCloudEnvironment { 'Commercial' }
    function Get-CIPPGovAppId { 'gov-app-id' }
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPSchemaExtensions.ps1')
}

Describe 'Get-CIPPSchemaExtensions cloud routing' {
    BeforeEach {
        $script:SavedRoot = $env:CIPPRootPath
        $script:SavedApp = $env:ApplicationID
        $env:CIPPRootPath = $RepoRoot
        $env:ApplicationID = 'sam-app-id'
        $script:Gets = [System.Collections.Generic.List[object]]::new()
        $script:Posts = [System.Collections.Generic.List[object]]::new()
        $script:Writes = [System.Collections.Generic.List[object]]::new()
        Mock Get-CIPPAzDataTableEntity { @([pscustomobject]@{ PartitionKey = ($Filter -replace "^PartitionKey eq '(.+)'$", '$1'); RowKey = 'cippUser'; JSON = '{"id":"cippUser","status":"Available","targetTypes":["User"],"properties":[]}' }) }
        Mock Add-CIPPAzDataTableEntity { $script:Writes.Add($Entity) }
        Mock New-GraphGetRequest { $script:Gets.Add([pscustomobject]@{ Uri = $uri; Tenant = $tenantid }); if ($uri -match 'schemaExtensions\?') { @() } else { [pscustomobject]@{ id = 'extabc_cippUser'; status = 'Available' } } }
        Mock New-GraphPOSTRequest { $script:Posts.Add([pscustomobject]@{ Uri = $Uri; Type = $type; Tenant = $tenantid }); [pscustomobject]@{ id = 'extabc_cippUser' } }
    }
    AfterEach {
        $env:CIPPRootPath = $script:SavedRoot
        $env:ApplicationID = $script:SavedApp
    }

    It 'reads and creates a government tenant''s extension as the Azure Government app, in that tenant' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $null = Get-CIPPSchemaExtensions -TenantFilter 'gov.us'
        $script:Gets[0].Uri | Should -BeLike "*owner eq 'gov-app-id'*"
        @($script:Gets.Tenant) | Should -Not -Contain $null
        @($script:Gets.Tenant | Select-Object -Unique) | Should -Be @('gov.us')
        @($script:Posts | Where-Object Type -EQ 'POST').Count | Should -Be 1
        @($script:Posts.Tenant | Select-Object -Unique) | Should -Be @('gov.us')
        Should -Invoke Get-CIPPAzDataTableEntity -ParameterFilter { $Filter -eq "PartitionKey eq 'SchemaExtensionGov'" }
        Should -Invoke Get-CIPPAzDataTableEntity -Times 0 -ParameterFilter { $Filter -eq "PartitionKey eq 'SchemaExtension'" }
        @($script:Writes.PartitionKey | Select-Object -Unique) | Should -Be @('SchemaExtensionGov')
    }

    It 'keeps a commercial tenant on CIPP-SAM in the partner tenant' {
        Mock Get-CIPPTenantRequestCloud { 'Commercial' }
        $null = Get-CIPPSchemaExtensions -TenantFilter 'contoso.com'
        $script:Gets[0].Uri | Should -BeLike "*owner eq 'sam-app-id'*"
        @($script:Gets.Tenant | Where-Object { $_ }) | Should -BeNullOrEmpty
        @($script:Posts.Tenant | Where-Object { $_ }) | Should -BeNullOrEmpty
        @($script:Writes.PartitionKey | Select-Object -Unique) | Should -Be @('SchemaExtension')
    }

    It 'does not look up a cloud without a single tenant' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $null = Get-CIPPSchemaExtensions -TenantFilter 'AllTenants'
        $null = Get-CIPPSchemaExtensions
        Should -Invoke Get-CIPPTenantRequestCloud -Times 0
        $script:Gets[0].Uri | Should -BeLike "*owner eq 'sam-app-id'*"
    }
}
