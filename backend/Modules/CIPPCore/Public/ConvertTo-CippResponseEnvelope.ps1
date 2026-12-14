function ConvertTo-CippResponseEnvelope {
    <#
    .SYNOPSIS
        Reshapes an HTTP response body into { Results, Metadata } when the request sends X-CIPP-Envelope: 1.
    .DESCRIPTION
        Without the header the response is returned untouched. Files, redirects, JSON-RPC, Public* endpoints, /me and
        bodies that are already serialised JSON keep their own shape.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param($Request, $Response)

    if ($null -eq $Response -or [string]$Request.Headers.'X-CIPP-Envelope' -ne '1') { return $Response }

    $Endpoint = [string]$Request.Params.CIPPEndpoint
    $Status = [int]$Response.StatusCode
    $Body = $Response.Body
    if ($Endpoint -match '^(ExecMcp|Public|me$)' -or ($Status -ge 300 -and $Status -lt 400) -or
        ($Response.ContentType -and [string]$Response.ContentType -notmatch 'json') -or
        $Body -is [byte[]] -or $Body -is [System.IO.Stream]) {
        return $Response
    }

    $IsRead = $Endpoint -match '^(List|View)'
    $State = if ($Status -ge 400) { 'error' } else { 'success' }

    if ($null -eq $Body) {
        $Envelope = @{ Results = @() }
    } elseif ($Body -is [string]) {
        if ($Body -match '^\s*[\[{]') {
            Write-Debug "Endpoint $Endpoint returned pre-serialised JSON; it keeps its own shape"
            return $Response
        }
        $Envelope = @{ Results = @(@{ resultText = $Body; state = $State }) }
    } elseif ($Body -is [System.Collections.IDictionary] -or $Body -is [System.Management.Automation.PSCustomObject]) {
        $Keys = if ($Body -is [System.Collections.IDictionary]) { @($Body.PSBase.Keys) } else { @($Body.PSObject.Properties.Name) }
        $ResultsKey = foreach ($Key in $Keys) { if ($Key -in 'Results', 'Result') { $Key; break } }
        if ($ResultsKey) {
            $Envelope = @{}
            foreach ($Key in $Keys) {
                if ($Key -ne $ResultsKey) { $Envelope[$Key] = $Body.$Key; continue }
                $Value = $Body.$Key
                if ($null -eq $Value) {
                    $Envelope.Results = @()
                } elseif ($Value -is [string] -or $Value -is [System.Collections.IDictionary] -or $Value -isnot [System.Collections.IEnumerable]) {
                    $Envelope.Results = @($Value)
                } else {
                    $Envelope.Results = $Value
                }
            }
        } elseif ($Keys -contains 'resultText') {
            $Envelope = @{ Results = @($Body) }
        } elseif ((-not $IsRead -or $Status -ge 400) -and ($Keys -match '^(error|message|error_description)$')) {
            $Text = foreach ($Key in 'error_description', 'Error', 'Message') { if ($Body.$Key) { $Body.$Key; break } }
            $Envelope = @{ Results = @(@{ resultText = [string]$Text; state = $State }) }
        } else {
            $Envelope = @{ Results = @($Body) }
        }
    } elseif ($Body -is [System.Collections.IEnumerable]) {
        $Envelope = @{ Results = $Body }
    } else {
        $Envelope = @{ Results = @($Body) }
    }

    if (-not $IsRead -or $Status -ge 400) {
        $Messages = [System.Collections.Generic.List[object]]::new()
        foreach ($Item in $Envelope.Results) {
            if ($Item -is [string]) {
                $Messages.Add(@{ resultText = $Item; state = $State })
                continue
            }
            if ($Item -is [System.Collections.IDictionary]) {
                if ($Item.Contains('resultText') -and -not $Item.Contains('state')) { $Item['state'] = $State }
            } elseif ($Item -is [System.Management.Automation.PSCustomObject]) {
                if ($null -ne $Item.PSObject.Properties['resultText'] -and $null -eq $Item.PSObject.Properties['state']) {
                    $Item.PSObject.Properties.Add([psnoteproperty]::new('state', $State))
                }
            }
            $Messages.Add($Item)
        }
        $Envelope.Results = $Messages
    }

    $Response.Body = $Envelope
    $Response
}
