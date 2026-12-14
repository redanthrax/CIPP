BeforeAll {
    if (-not ('Microsoft.Azure.Functions.PowerShellWorker.HttpResponseContext' -as [type])) {
        Add-Type -TypeDefinition 'namespace Microsoft.Azure.Functions.PowerShellWorker { public class HttpResponseContext { public object StatusCode { get; set; } public object Body { get; set; } } }'
    }
    $CoreRoot = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSCommandPath))) 'Modules/CIPPCore/Public'
    . (Join-Path $CoreRoot 'ConvertTo-CippResponseEnvelope.ps1')

    function Get-Envelope {
        param($Endpoint, $Body, $Status = 200, $ContentType, [switch]$NoHeader)
        $Headers = if ($NoHeader) { @{} } else { @{ 'X-CIPP-Envelope' = '1' } }
        $Request = [pscustomobject]@{ Params = @{ CIPPEndpoint = $Endpoint }; Headers = $Headers }
        $Response = [HttpResponseContext]@{ StatusCode = $Status; Body = $Body; ContentType = $ContentType }
        ConvertTo-CippResponseEnvelope -Request $Request -Response $Response
    }

    $script:OriginalRoot = $env:CIPPRootPath
    $script:OriginalPickers = [System.Environment]::GetEnvironmentVariable('CIPP_PICKER_FIELDS')
    [System.Environment]::SetEnvironmentVariable('CIPP_PICKER_FIELDS', $null)
    $null = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Config') -Force
    Set-Content -Path (Join-Path $TestDrive 'Config/openapi.json') -Value @'
{
  "paths": {
    "/api/ExecPicker": {
      "post": {
        "requestBody": { "content": { "application/json": { "schema": {
          "type": "object",
          "properties": {
            "user": { "$ref": "#/components/schemas/LabelValue" },
            "users": { "type": "array", "items": { "$ref": "#/components/schemas/LabelValue" } },
            "note": { "type": "string" }
          }
        } } } }
      }
    }
  }
}
'@
    $env:CIPPRootPath = $TestDrive

    $null = New-Module -Name EnvelopeCore -ArgumentList $CoreRoot -ScriptBlock {
        param($Root)
        function Initialize-CippRequestContext {}
        function Set-CippUserAgentContext { param($Headers) }
        function Get-CIPPFeatureFlag { @() }
        function Write-LogMessage { param($headers, $API, $tenant, $message, $Sev, $LogData) }
        function Measure-CippTask { param($TaskName, $Metadata, $Script) & $Script }
        function Test-CIPPAccess {
            param($Request, [switch]$TenantList, [switch]$GroupList, [switch]$GroupsByTenant)
            if ($TenantList) { return @('AllTenants') }
            if ($GroupList) { return @('AllGroups') }
            if ($GroupsByTenant) { return $false }
            $true
        }
        $script:CippAllowedTenantsStorage = [pscustomobject]@{ Value = $null }
        $script:CippAllowedGroupsStorage = [pscustomobject]@{ Value = $null }
        $script:CippGroupsVisibleByTenantStorage = [pscustomobject]@{ Value = $null }
        . (Join-Path $Root 'Entrypoints/HTTP Functions/New-CippCoreRequest.ps1')
        . (Join-Path $Root 'Get-CippErrorStatusCode.ps1')
        . (Join-Path $Root 'ConvertTo-CippResponseEnvelope.ps1')
        Export-ModuleMember -Function New-CippCoreRequest
    }
    $null = New-Module -Name EnvelopeHttp -ScriptBlock {
        function Invoke-ListWidget {
            param($Request, $TriggerMetadata)
            $Response = [pscustomobject]@{ StatusCode = 200; Body = @(@{ id = '1' }, @{ id = '2' }) }
            $Response.PSObject.TypeNames.Insert(0, 'Microsoft.Azure.Functions.PowerShellWorker.HttpResponseContext')
            $Response
        }
        function Invoke-ExecPicker {
            param($Request, $TriggerMetadata)
            $Response = [pscustomobject]@{ StatusCode = 200; Body = @{ Results = @(@{ user = $Request.Body.user.value; users = @($Request.Body.users.value); note = $Request.Body.note }) } }
            $Response.PSObject.TypeNames.Insert(0, 'Microsoft.Azure.Functions.PowerShellWorker.HttpResponseContext')
            $Response
        }
        Export-ModuleMember -Function Invoke-*
    }

    function Send-Request {
        param($Endpoint, $Headers)
        New-CippCoreRequest -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = $Endpoint }; Headers = $Headers; Query = @{ tenantFilter = 'contoso.com' }; Body = $null }) -TriggerMetadata @{}
    }
}

AfterAll {
    Remove-Module EnvelopeCore, EnvelopeHttp -Force -ErrorAction SilentlyContinue
    $env:CIPPRootPath = $script:OriginalRoot
    [System.Environment]::SetEnvironmentVariable('CIPP_PICKER_FIELDS', $script:OriginalPickers)
}

Describe 'ConvertTo-CippResponseEnvelope' {
    It 'leaves the response untouched without the header' {
        $Body = @(@{ id = '1' })
        $Result = Get-Envelope -Endpoint 'ListThings' -Body $Body -NoHeader
        [object]::ReferenceEquals($Result.Body, $Body) | Should -BeTrue
    }

    It 'leaves <Case> untouched' -ForEach @(
        @{ Case = 'JSON-RPC'; Endpoint = 'ExecMcp'; Body = @{ jsonrpc = '2.0' }; Status = 200; ContentType = $null }
        @{ Case = 'a Public endpoint'; Endpoint = 'PublicWebhooks'; Body = 'ok'; Status = 200; ContentType = $null }
        @{ Case = '/me'; Endpoint = 'me'; Body = @{ clientPrincipal = $null }; Status = 200; ContentType = $null }
        @{ Case = 'a redirect'; Endpoint = 'ExecThing'; Body = 'moved'; Status = 302; ContentType = $null }
        @{ Case = 'a file'; Endpoint = 'ExecGetReportPdf'; Body = [byte[]](1, 2); Status = 200; ContentType = 'application/pdf' }
        @{ Case = 'pre-serialised JSON'; Endpoint = 'ListThings'; Body = ' [{"id":"1"}]'; Status = 200; ContentType = $null }
    ) {
        $Result = Get-Envelope -Endpoint $Endpoint -Body $Body -Status $Status -ContentType $ContentType
        [object]::ReferenceEquals($Result.Body, $Body) | Should -BeTrue
    }

    It 'turns a string into a message with state <State> for status <Status>' -ForEach @(
        @{ Status = 200; State = 'success' }
        @{ Status = 404; State = 'error' }
    ) {
        $Result = Get-Envelope -Endpoint 'ExecThing' -Body 'Done' -Status $Status
        $Result.Body.Results.Count | Should -Be 1
        $Result.Body.Results[0].resultText | Should -Be 'Done'
        $Result.Body.Results[0].state | Should -Be $State
    }

    It 'turns an empty body into an empty array' {
        $Result = Get-Envelope -Endpoint 'ListThings' -Body $null
        ($Result.Body | ConvertTo-Json -Compress) | Should -Be '{"Results":[]}'
    }

    It 'passes a list of rows through without copying it' {
        $Rows = [System.Collections.Generic.List[object]]::new()
        $Rows.Add(@{ id = '1' })
        $Result = Get-Envelope -Endpoint 'ListThings' -Body $Rows
        [object]::ReferenceEquals($Result.Body.Results, $Rows) | Should -BeTrue
    }

    It 'wraps a single record from a List endpoint as one row' {
        $Result = Get-Envelope -Endpoint 'ListQuota' -Body ([pscustomobject]@{ Percentage = 40; Message = 'fine' })
        @($Result.Body.Results).Count | Should -Be 1
        $Result.Body.Results[0].Percentage | Should -Be 40
    }

    It 'renames <Key> to Results and keeps Metadata and other keys' -ForEach @(
        @{ Key = 'Result' }
        @{ Key = 'results' }
    ) {
        $Body = @{ $Key = @('a', 'b'); Metadata = @{ nextLink = 'x' }; DeploymentId = 'd1' }
        $Result = Get-Envelope -Endpoint 'ListThings' -Body $Body
        @($Result.Body.Keys) | Should -Contain 'Results'
        @($Result.Body.Keys) | Should -Not -Contain 'Result'
        $Result.Body.Results | Should -Be @('a', 'b')
        $Result.Body.Metadata.nextLink | Should -Be 'x'
        $Result.Body.DeploymentId | Should -Be 'd1'
    }

    It 'makes a single Results value an array' {
        $Result = Get-Envelope -Endpoint 'ListThings' -Body @{ Results = @{ id = '1' } }
        ($Result.Body | ConvertTo-Json -Compress -Depth 5) | Should -Be '{"Results":[{"id":"1"}]}'
    }

    It 'makes an empty Results value an empty array' {
        $Result = Get-Envelope -Endpoint 'ListThings' -Body @{ Results = $null }
        ($Result.Body | ConvertTo-Json -Compress) | Should -Be '{"Results":[]}'
    }

    It 'keeps strings in a List response as rows' {
        $Result = Get-Envelope -Endpoint 'ListDomains' -Body @{ Results = @('contoso.com') }
        $Result.Body.Results | Should -Be @('contoso.com')
    }

    It 'turns strings in an action response into messages and adds a missing state' {
        $Body = @{ Results = @('Added', @{ resultText = 'Failed'; state = 'error' }, [pscustomobject]@{ resultText = 'Kept' }) }
        $Result = Get-Envelope -Endpoint 'ExecThing' -Body $Body
        $Result.Body.Results[0].resultText | Should -Be 'Added'
        $Result.Body.Results[0].state | Should -Be 'success'
        $Result.Body.Results[1].state | Should -Be 'error'
        $Result.Body.Results[2].state | Should -Be 'success'
    }

    It 'treats a single message body as a message' {
        $Result = Get-Envelope -Endpoint 'ListThings' -Body @{ resultText = 'Queued'; state = 'info' } -Status 202
        @($Result.Body.Results).Count | Should -Be 1
        $Result.Body.Results[0].state | Should -Be 'info'
    }

    It 'turns an error object into a message (<Endpoint>, <Status>)' -ForEach @(
        @{ Endpoint = 'ExecGDAPTrace'; Status = 400; Body = @{ Error = 'UPN is required' }; Text = 'UPN is required' }
        @{ Endpoint = 'ListThings'; Status = 500; Body = [pscustomobject]@{ error = 'x'; error_description = 'Token expired' }; Text = 'Token expired' }
        @{ Endpoint = 'AddThing'; Status = 200; Body = @{ Success = $true; Message = 'Saved' }; Text = 'Saved' }
    ) {
        $Result = Get-Envelope -Endpoint $Endpoint -Body $Body -Status $Status
        $Result.Body.Results[0].resultText | Should -Be $Text
        $Result.Body.Results[0].state | Should -Be $(if ($Status -ge 400) { 'error' } else { 'success' })
    }
}

Describe 'New-CippCoreRequest with X-CIPP-Envelope' {
    It 'returns rows unchanged without the header' {
        $Response = Send-Request 'ListWidget' @{}
        $Response.Body.Count | Should -Be 2
        $Response.Body[0].id | Should -Be '1'
    }

    It 'wraps rows in Results with the header' {
        $Response = Send-Request 'ListWidget' @{ 'X-CIPP-Envelope' = '1' }
        $Response.Body.Results.Count | Should -Be 2
    }

    It 'returns its own errors as messages with the header' {
        $Response = Send-Request 'ListMissing' @{ 'X-CIPP-Envelope' = '1' }
        [int]$Response.StatusCode | Should -Be 404
        $Response.Body.Results[0].resultText | Should -Be 'Endpoint not found'
        $Response.Body.Results[0].state | Should -Be 'error'
    }

    It 'keeps its own errors as strings without the header' {
        $Response = Send-Request 'ListMissing' @{}
        $Response.Body | Should -Be 'Endpoint not found'
    }
}

Describe 'New-CippCoreRequest picker fields with X-CIPP-Envelope' {
    BeforeAll {
        function Send-Picker {
            param($Body, [switch]$NoHeader)
            $Headers = if ($NoHeader) { @{} } else { @{ 'X-CIPP-Envelope' = '1' } }
            $Response = New-CippCoreRequest -Request ([pscustomobject]@{ Params = @{ CIPPEndpoint = 'ExecPicker' }; Headers = $Headers; Query = @{}; Body = $Body }) -TriggerMetadata @{}
            $Response.Body.Results[0]
        }
    }

    It 'wraps plain values for picker fields in a <Kind> body' -ForEach @(
        @{ Kind = 'object'; Body = [pscustomobject]@{ user = 'a@contoso.com'; users = @('a', 'b'); note = 'n' } }
        @{ Kind = 'hashtable'; Body = @{ user = 'a@contoso.com'; users = @('a', 'b'); note = 'n' } }
    ) {
        $Row = Send-Picker $Body
        $Row.user | Should -Be 'a@contoso.com'
        $Row.users | Should -Be @('a', 'b')
        $Row.note | Should -Be 'n'
    }

    It 'wraps a single plain value sent for a picker list' {
        (Send-Picker ([pscustomobject]@{ users = 'only' })).users | Should -Be @('only')
    }

    It 'leaves picker objects as they are' {
        $Body = [pscustomobject]@{ user = @{ label = 'Adele'; value = 'a@contoso.com' }; users = @(@{ label = 'A'; value = 'a' }) }
        $Row = Send-Picker $Body
        $Row.user | Should -Be 'a@contoso.com'
        $Row.users | Should -Be @('a')
    }

    It 'does not touch a request without the header' {
        (Send-Picker ([pscustomobject]@{ user = 'a@contoso.com' }) -NoHeader).user | Should -BeNullOrEmpty
    }
}
