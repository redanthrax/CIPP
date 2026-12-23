# Pester tests for Invoke-CIPPDBCacheCollection cloud support.

BeforeAll {
    $RepoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))
    $script:RepoRoot = $RepoRoot
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Invoke-CIPPDBCacheCollection.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Get-CIPPDBCacheSchedule.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Get-CIPPCloudFeatureSupport.ps1')
    . (Join-Path $RepoRoot 'Modules/CIPPCore/Public/Functions/Test-CIPPCloudFeatureSupport.ps1')

    function Get-CIPPTenantRequestCloud { param($TenantFilter) }
    function Write-LogMessage { param($API, $tenant, $message, $sev, $LogData) }
    $script:TeamsTypes = @('CsTeamsMeetingPolicy', 'CsTeamsCallingPolicy', 'CsTeamsClientConfiguration', 'CsExternalAccessPolicy',
        'CsTenantFederationConfiguration', 'CsTeamsMessagingPolicy', 'CsTeamsFilesPolicy', 'CsTeamsMessagingConfiguration',
        'CsTeamsGuestCallingConfiguration', 'CsTeamsGuestMeetingConfiguration', 'CsTeamsGuestMessagingConfiguration', 'CsTeamsAppPermissionPolicy',
        'Teams', 'TeamsActivity', 'TeamsVoice', 'TeamsResourceAccounts')
    $script:CopilotTypes = @('CopilotUsageUserDetail', 'CopilotUserCountSummary', 'CopilotUserCountTrend', 'CopilotReadinessActivity')
    foreach ($Type in $script:TeamsTypes + $script:CopilotTypes) {
        $null = New-Item -Path "function:script:Set-CIPPDBCache$Type" -Value ([scriptblock]::Create("param(`$TenantFilter, `$QueueId) `$script:Collected.Add('$Type')")) -Force
    }

    $script:PreviousRoot = $env:CIPPRootPath
    $env:CIPPRootPath = $RepoRoot
}

AfterAll { $env:CIPPRootPath = $script:PreviousRoot }

Describe 'Invoke-CIPPDBCacheCollection cloud support' {
    BeforeEach {
        $script:CIPPCloudFeatureSupport = $null
        $script:Collected = [System.Collections.Generic.List[string]]::new()
        Mock Write-LogMessage {}
    }

    It 'collects every Teams cache type for a Commercial tenant and logs nothing' {
        Mock Get-CIPPTenantRequestCloud { 'Commercial' }
        Mock Get-CIPPCloudFeatureSupport {}
        $Result = Invoke-CIPPDBCacheCollection -CollectionType 'Teams' -TenantFilter 'contoso.onmicrosoft.com' 6>$null

        @($script:Collected) | Should -Be $script:TeamsTypes
        $Result.Total | Should -Be $script:TeamsTypes.Count
        $Result.Failed | Should -Be 0
        Should -Invoke Write-LogMessage -Times 0 -Exactly
        Should -Invoke Get-CIPPCloudFeatureSupport -Times 0 -Exactly
    }

    It 'collects every Teams cache type for a government tenant' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $null = Invoke-CIPPDBCacheCollection -CollectionType 'Teams' -TenantFilter 'gov.onmicrosoft.us' 6>$null

        @($script:Collected) | Should -Be $script:TeamsTypes
        Should -Invoke Write-LogMessage -Times 0 -Exactly
    }

    It 'leaves out the unsupported cache types for a government tenant with one informational log line' {
        Mock Get-CIPPTenantRequestCloud { 'USGovHigh' }
        $Result = Invoke-CIPPDBCacheCollection -CollectionType 'CopilotUsage' -TenantFilter 'gov.onmicrosoft.us' 6>$null

        @($script:Collected) | Should -Be @('CopilotUsageUserDetail', 'CopilotUserCountSummary', 'CopilotUserCountTrend')
        $Result.Failed | Should -Be 0
        Should -Invoke Write-LogMessage -Times 1 -Exactly
        Should -Invoke Write-LogMessage -Times 1 -Exactly -ParameterFilter { $sev -eq 'Info' -and $message -like '*1 CopilotUsage cache type(s) not supported for USGovHigh*' }
    }

    It 'collects everything when the cloud cannot be resolved' {
        Mock Get-CIPPTenantRequestCloud { throw 'no marker' }
        $null = Invoke-CIPPDBCacheCollection -CollectionType 'Teams' -TenantFilter 'contoso.onmicrosoft.com' 6>$null
        @($script:Collected) | Should -Be $script:TeamsTypes
    }
}
