# The API contract: response shapes the dispatcher cannot normalise, UI shaping in List* rows, picker objects in requests.
# The allow-list may only shrink. List what is left with Tests/Get-CippEntrypointContractOffender.ps1.

BeforeAll {
    $TestsRoot = Split-Path -Parent $PSScriptRoot
    $script:Offences = @(& (Join-Path $TestsRoot 'Get-CippEntrypointContractOffender.ps1'))
    $script:AllowList = Get-Content -Path (Join-Path $PSScriptRoot 'EntrypointContract.AllowList.json') -Raw | ConvertFrom-Json -AsHashtable
}

Describe 'HTTP entrypoint API contract' {
    It 'finds entrypoints to inspect' {
        $script:Offences.Count | Should -BeGreaterThan 0
    }

    It '<_>: no new offenders and no stale allow-list entries' -ForEach @(
        'PreSerialisedBody', 'ResultsKeySpelling', 'ExtraTopLevelKey', 'MessageWithoutState', 'PickerRequestField',
        'LabelValueRow', 'JoinedField', 'OutStringField', 'PlaceholderField', 'EmbeddedJsonField', 'FormattedDateField'
    ) {
        $Rule = $_
        $Allowed = [System.Collections.Generic.HashSet[string]]::new([string[]]@($script:AllowList[$Rule]))
        $Found = $script:Offences.Where({ $_.Rule -eq $Rule })
        $FoundEndpoints = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Found.Endpoint))

        $New = foreach ($Offence in $Found) {
            if (-not $Allowed.Contains($Offence.Endpoint)) { "$($Offence.Endpoint):$($Offence.Line)  $($Offence.Text)" }
        }
        $Stale = foreach ($Endpoint in $Allowed) {
            if (-not $FoundEndpoints.Contains($Endpoint)) { $Endpoint }
        }

        @($New) -join "`n" | Should -BeNullOrEmpty -Because "fix these instead of allow-listing them:`n$(@($New) -join "`n")"
        @($Stale) -join "`n" | Should -BeNullOrEmpty -Because "these are fixed; remove them from EntrypointContract.AllowList.json:`n$(@($Stale) -join "`n")"
    }
}
