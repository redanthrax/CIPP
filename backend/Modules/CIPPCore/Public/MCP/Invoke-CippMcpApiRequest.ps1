function Invoke-CippMcpApiRequest {
    <#
    .SYNOPSIS
        Executes one catalog tool by re-dispatching it through the CIPP API router.
    .DESCRIPTION
        Invokes the corresponding /api endpoint via New-CippCoreRequest using the caller's own
        principal headers. This guarantees Test-CIPPAccess (RBAC + tenant scoping + logging) runs
        for every tool call exactly as for a normal API request. The synthetic request is tagged
        with 'X-CIPP-Origin: mcp' so model-initiated calls are distinguishable in logs.
        Returns an MCP tool result object ({ content, isError }). Not an HTTP entrypoint.

        The request asks for the standard { Results, Metadata } response. Results is unwrapped so
        every tool answers with its data at the top level; Metadata and any other keys are returned
        as a second content block. An error answers with its messages as plain text.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Request,
        $TriggerMetadata,
        [string]$ToolName,
        $Arguments,
        [string]$Method = 'GET',
        # Wire-name -> real-name map from the catalog entry (_paramAlias), for parameters that
        # had to be renamed to satisfy the MCP property-name rules.
        [hashtable]$ParamAlias,
        # The tool's inputSchema from the catalog entry, used to coerce argument shapes (a bare
        # string sent for a { value } LabelValue field is wrapped so the endpoint's .value read
        # resolves instead of silently dropping the scope).
        $InputSchema
    )

    $ArgHash = ConvertTo-CippMcpHashtable -InputObject $Arguments

    # Reshape arguments to the tool's schema before dispatch: a caller that sends a bare string
    # for an autocomplete/select (LabelValue) field would otherwise make the endpoint's
    # $Field.value read resolve to $null, silently dropping a query scope and returning an
    # unscoped 200. Done on the wire-named args, before the OData alias reversal below, because
    # the schema is keyed by the same wire names.
    if ($InputSchema) {
        $ArgHash = ConvertTo-CippMcpArgumentShape -Arguments $ArgHash -InputSchema $InputSchema
    }

    # Restore any parameter renamed for the wire. OData options ('$filter', '$top', ...) are
    # advertised as odata_filter / odata_top because MCP property names cannot contain '$';
    # the endpoint still reads the original name, so translate back before dispatching.
    if ($ParamAlias -and $ParamAlias.Count -gt 0) {
        foreach ($Alias in $ParamAlias.GetEnumerator()) {
            if ($ArgHash.ContainsKey($Alias.Key)) {
                $ArgHash[$Alias.Value] = $ArgHash[$Alias.Key]
                $ArgHash.Remove($Alias.Key)
            }
        }
    }

    # Clone caller headers (preserves the EasyAuth principal) and tag the origin for auditing.
    $Headers = ConvertTo-CippMcpHashtable -InputObject $Request.Headers
    $Headers['X-CIPP-Origin'] = 'mcp'
    $Headers['X-CIPP-Envelope'] = '1'

    $Query = @{}
    $Body = @{}
    if ($Method -eq 'POST') { $Body = $ArgHash } else { $Query = $ArgHash }

    $InnerRequest = [pscustomobject]@{
        Params  = @{ CIPPEndpoint = $ToolName }
        Method  = $Method
        Headers = $Headers
        Query   = $Query
        Body    = $Body
    }

    try {
        $Response = New-CippCoreRequest -Request $InnerRequest -TriggerMetadata $TriggerMetadata
    } catch {
        return [ordered]@{
            content = @(@{ type = 'text'; text = "Tool execution failed: $($_.Exception.Message)" })
            isError = $true
        }
    }

    $IsError = $null -ne $Response.StatusCode -and [int]$Response.StatusCode -ge 400
    $ResultBody = $Response.Body
    $Metadata = $null

    $Keys = if ($ResultBody -is [System.Collections.IDictionary]) {
        @($ResultBody.PSBase.Keys)
    } elseif ($ResultBody -is [System.Management.Automation.PSCustomObject]) {
        @($ResultBody.PSObject.Properties.Name)
    } else {
        @()
    }
    $PayloadKey = foreach ($Key in $Keys) { if ($Key -in 'Results', 'Result') { $Key; break } }
    if ($PayloadKey) {
        $Extras = [ordered]@{}
        foreach ($Key in $Keys) {
            if ($Key -eq $PayloadKey) { continue }
            $Value = $ResultBody.$Key
            if ($Key -ne 'Metadata') {
                $Extras[$Key] = $Value
            } elseif ($Value -is [System.Collections.IDictionary]) {
                foreach ($Name in $Value.PSBase.Keys) { $Extras[$Name] = $Value[$Name] }
            } elseif ($Value -is [System.Management.Automation.PSCustomObject]) {
                foreach ($Property in $Value.PSObject.Properties) { $Extras[$Property.Name] = $Property.Value }
            } elseif (-not [string]::IsNullOrWhiteSpace([string]$Value)) {
                $Extras['Metadata'] = $Value
            }
        }
        if ($Extras.Count -gt 0) { $Metadata = $Extras }
        $ResultBody = $ResultBody.$PayloadKey

        if ($IsError) {
            $Lines = foreach ($Item in @($ResultBody)) { if ($Item -is [string]) { $Item } elseif ($Item.resultText) { $Item.resultText } }
            if ($Lines) { $ResultBody = @($Lines) -join "`n" }
        }
    }

    # Metadata carries the paging cursor (nextLink) on the endpoints that page, so dropping it
    # would silently hide that there is more data. It rides along as its own content block
    # rather than being merged back into the payload, which would reintroduce the envelope.
    $HasMetadata = if ($null -eq $Metadata) {
        $false
    } elseif ($Metadata -is [System.Collections.IDictionary]) {
        $Metadata.Count -gt 0
    } elseif ($Metadata -is [System.Management.Automation.PSCustomObject]) {
        @($Metadata.PSObject.Properties).Count -gt 0
    } else {
        -not [string]::IsNullOrWhiteSpace([string]$Metadata)
    }

    # -InputObject, not the pipeline: piping unrolls the collection, so a one-row result
    # serialises as a bare object and an empty one as an empty string. The same tool then
    # changes JSON shape with the row count - ListDomains returned an array for a tenant
    # with five domains and an object for a tenant with one - which is unusable for a
    # caller that has to parse it.
    $Text = if ($ResultBody -is [string]) { $ResultBody } else { ConvertTo-Json -InputObject $ResultBody -Depth 20 -Compress }

    $Content = [System.Collections.Generic.List[object]]::new()
    $Content.Add(@{ type = 'text'; text = "$Text" })
    if ($HasMetadata) {
        $MetaText = if ($Metadata -is [string]) { $Metadata } else { $Metadata | ConvertTo-Json -Depth 20 -Compress }
        $Content.Add(@{ type = 'text'; text = "Response metadata (paging cursor and query context): $MetaText" })
    }

    return [ordered]@{
        content = @($Content)
        isError = $IsError
    }
}
