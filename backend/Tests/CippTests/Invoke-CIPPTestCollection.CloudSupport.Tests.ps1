# Pester tests for Invoke-CIPPTestCollection cloud support.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Invoke-CIPPTestCollection.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Get-CIPPCloudFeatureSupport.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-CIPPCloudFeatureSupport.ps1')

    function Get-CIPPTenantRequestCloud { param($TenantFilter) }
    function Get-CippTestSuitePatterns { @{ ZTNA = 'Invoke-CippTestZTNA*' } }
    function Get-CippTable { param($tablename) @{ Context = 'stub' } }
    function Add-CIPPAzDataTableEntity { param($Context, $Entity, [switch]$Force) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    # The collection runs the suite's tests from the CIPPTests module's exports.
    $null = New-Module -Name CIPPTests -ScriptBlock {
        function Invoke-CippTestZTNA21822 { param($Tenant) $global:CippCloudTestRan.Add('ZTNA21822') }
        function Invoke-CippTestZTNA21001 { param($Tenant) $global:CippCloudTestRan.Add('ZTNA21001') }
    } | Import-Module -Force -PassThru

    $script:PreviousRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot
}

AfterAll {
    $env:CIPPRootPath = $script:PreviousRoot
    Remove-Module -Name CIPPTests -Force -ErrorAction SilentlyContinue
    Remove-Variable -Name CippCloudTestRan -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Invoke-CIPPTestCollection cloud support' {
    BeforeEach {
        $script:CIPPCloudFeatureSupport = $null
        $script:CippTestSuiteCommands = $null
        $global:CippCloudTestRan = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogMessage {}
    }

    It 'runs every test for a Commercial tenant and logs nothing' {
        Mock Get-CIPPTenantRequestCloud { 'Commercial' }
        Mock Get-CIPPCloudFeatureSupport {}
        $Result = Invoke-CIPPTestCollection -SuiteName 'ZTNA' -TenantFilter 'contoso.onmicrosoft.com' 6>$null

        @($global:CippCloudTestRan | Sort-Object) | Should -Be @('ZTNA21001', 'ZTNA21822')
        $Result.Total | Should -Be 2
        Should -Invoke Write-LogMessage -Times 0 -Exactly
        Should -Invoke Get-CIPPCloudFeatureSupport -Times 0 -Exactly
    }

    It 'skips a test the government cloud cannot run with one informational log line' {
        Mock Get-CIPPTenantRequestCloud { 'USGovDoD' }
        $Result = Invoke-CIPPTestCollection -SuiteName 'ZTNA' -TenantFilter 'gov.onmicrosoft.us' 6>$null

        @($global:CippCloudTestRan) | Should -Be @('ZTNA21001')
        $Result.Total | Should -Be 1
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $message -like '*1 ZTNA test(s) not supported for USGovDoD tenants: ZTNA21822' }
    }
}
