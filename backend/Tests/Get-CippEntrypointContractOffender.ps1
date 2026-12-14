#Requires -Version 7.0
using namespace System.Management.Automation.Language
<#
.SYNOPSIS
    Lists HTTP entrypoints that break the API contract: response shape, List* row content and request shape.
.DESCRIPTION
    Used by Static/EntrypointContract.Tests.ps1. Run it directly to see what is left to clean up, or with -AsAllowList
    to print the allow-list JSON for the current tree.
.EXAMPLE
    pwsh backend/Tests/Get-CippEntrypointContractOffender.ps1 | Group-Object Rule
#>
[CmdletBinding()]
param(
    [string]$EntrypointRoot = (Join-Path $PSScriptRoot '../Modules/CIPPHTTP/Public/Entrypoints/HTTP Functions'),
    [switch]$AsAllowList
)

$ExemptPattern = '^Invoke-(ExecMcp|Public)'
$IsoFormat = '[''"](yyyy-MM-dd(THH:mm(:ss(\.f+)?)?(Z|K|zzz)?)?|o|s|u)[''"]'
$Placeholders = [System.Collections.Generic.HashSet[string]]::new([string[]]@('No Data', 'N/A'), [System.StringComparer]::OrdinalIgnoreCase)

function Get-InnerExpression {
    param($Node)
    while ($true) {
        if ($Node -is [PipelineAst] -and $Node.PipelineElements.Count -eq 1) { $Node = $Node.PipelineElements[0]; continue }
        if ($Node -is [CommandExpressionAst]) { $Node = $Node.Expression; continue }
        if ($Node -is [ConvertExpressionAst]) { $Node = $Node.Child; continue }
        if ($Node -is [ParenExpressionAst]) { $Node = $Node.Pipeline; continue }
        return $Node
    }
}

function Get-KeyName {
    param($KeyAst)
    if ($KeyAst -is [StringConstantExpressionAst]) { return $KeyAst.Value }
    return $KeyAst.Extent.Text.Trim('''', '"')
}

function Test-IsSerialiser {
    param($Node)
    if ($Node -is [PipelineAst] -and $Node.PipelineElements.Count -gt 1) {
        $Last = $Node.PipelineElements[-1]
        return $Last -is [CommandAst] -and $Last.GetCommandName() -eq 'ConvertTo-Json'
    }
    $Inner = Get-InnerExpression $Node
    if ($Inner -is [CommandAst]) { return $Inner.GetCommandName() -eq 'ConvertTo-Json' }
    return $Inner -is [InvokeMemberExpressionAst] -and $Inner.Member.Extent.Text -eq 'ToJson'
}

function Test-ContainsSerialiser {
    param($Node)
    $null -ne $Node.Find({
            param($N)
            ($N -is [CommandAst] -and $N.GetCommandName() -eq 'ConvertTo-Json') -or
            ($N -is [InvokeMemberExpressionAst] -and $N.Member.Extent.Text -eq 'ToJson')
        }, $true)
}

function ConvertTo-Offence {
    param($Rule, $Endpoint, $Node)
    $Text = ($Node.Extent.Text -replace '\s+', ' ')
    [pscustomobject]@{
        Rule     = $Rule
        Endpoint = $Endpoint
        Line     = $Node.Extent.StartLineNumber
        Text     = $Text.Substring(0, [Math]::Min(120, $Text.Length))
    }
}

$Offences = foreach ($File in Get-ChildItem -Path $EntrypointRoot -Filter 'Invoke-*.ps1' -Recurse -File) {
    $Endpoint = $File.BaseName
    if ($Endpoint -match $ExemptPattern) { continue }
    $Ast = [Parser]::ParseFile($File.FullName, [ref]$null, [ref]$null)
    $IsView = $Endpoint.StartsWith('Invoke-ListView', [System.StringComparison]::OrdinalIgnoreCase)
    $IsList = -not $IsView -and $Endpoint.StartsWith('Invoke-List', [System.StringComparison]::OrdinalIgnoreCase)

    $Assignments = @{}
    foreach ($Assign in $Ast.FindAll({ param($N) $N -is [AssignmentStatementAst] -and $N.Left -is [VariableExpressionAst] }, $true)) {
        $Name = $Assign.Left.VariablePath.UserPath
        if (-not $Assignments[$Name]) { $Assignments[$Name] = [System.Collections.Generic.List[object]]::new() }
        $Assignments[$Name].Add($Assign.Right)
    }

    $Hashtables = $Ast.FindAll({ param($N) $N -is [HashtableAst] }, $true)
    $Bodies = [System.Collections.Generic.List[object]]::new()
    foreach ($Table in $Hashtables) {
        $Keys = foreach ($Pair in $Table.KeyValuePairs) { Get-KeyName $Pair.Item1 }
        if ('StatusCode' -notin $Keys) { continue }
        foreach ($Pair in $Table.KeyValuePairs) {
            if ((Get-KeyName $Pair.Item1) -ne 'Body') { continue }
            $Inner = Get-InnerExpression $Pair.Item2
            if ($Inner -is [VariableExpressionAst] -and $Assignments[$Inner.VariablePath.UserPath]) {
                foreach ($Right in $Assignments[$Inner.VariablePath.UserPath]) { $Bodies.Add($Right) }
            } else {
                $Bodies.Add($Pair.Item2)
            }
        }
    }

    foreach ($Body in $Bodies) {
        if (Test-IsSerialiser $Body) {
            ConvertTo-Offence 'PreSerialisedBody' $Endpoint $Body
            continue
        }
        $Inner = Get-InnerExpression $Body
        if ($Inner -isnot [HashtableAst]) { continue }
        $Keys = foreach ($Pair in $Inner.KeyValuePairs) { Get-KeyName $Pair.Item1 }
        if (-not ($Keys -match '^(results?|metadata)$')) { continue }
        foreach ($Pair in $Inner.KeyValuePairs) {
            $Key = Get-KeyName $Pair.Item1
            if ($Key -cin 'Result', 'result', 'results') {
                ConvertTo-Offence 'ResultsKeySpelling' $Endpoint $Pair.Item1
            } elseif ($Key -notin 'Results', 'Metadata') {
                ConvertTo-Offence 'ExtraTopLevelKey' $Endpoint $Pair.Item1
            }
        }
    }

    foreach ($Table in $Hashtables) {
        $Keys = foreach ($Pair in $Table.KeyValuePairs) { Get-KeyName $Pair.Item1 }
        if ('resultText' -in $Keys -and 'state' -notin $Keys) {
            ConvertTo-Offence 'MessageWithoutState' $Endpoint $Table
        }
        if ($IsList -and 'label' -in $Keys -and 'value' -in $Keys) {
            ConvertTo-Offence 'LabelValueRow' $Endpoint $Table
        }
    }

    if (-not $IsView) {
        foreach ($Member in $Ast.FindAll({
                param($N)
                $N -is [MemberExpressionAst] -and $N.Member.Extent.Text -in 'value', 'label' -and
                $N.Expression.Extent.Text -match '^\$Request\.Body\.\w+$'
            }, $true)) {
            ConvertTo-Offence 'PickerRequestField' $Endpoint $Member
        }
    }

    if (-not $IsList) { continue }

    $Fields = [System.Collections.Generic.List[object]]::new()
    foreach ($Convert in $Ast.FindAll({ param($N) $N -is [ConvertExpressionAst] -and $N.Type.TypeName.Name -eq 'PSCustomObject' -and $N.Child -is [HashtableAst] }, $true)) {
        foreach ($Pair in $Convert.Child.KeyValuePairs) { $Fields.Add($Pair.Item2) }
    }
    foreach ($Table in $Hashtables) {
        $Keys = foreach ($Pair in $Table.KeyValuePairs) { Get-KeyName $Pair.Item1 }
        if (-not ($Keys -match '^(n|name|l|label)$') -or -not ($Keys -match '^(e|expression)$')) { continue }
        foreach ($Pair in $Table.KeyValuePairs) {
            if ((Get-KeyName $Pair.Item1) -match '^(e|expression)$') { $Fields.Add($Pair.Item2) }
        }
    }
    foreach ($Invoke in $Ast.FindAll({ param($N) $N -is [InvokeMemberExpressionAst] -and $N.Expression.Extent.Text -eq '[psnoteproperty]' -and $N.Arguments.Count -eq 2 }, $true)) {
        $Fields.Add($Invoke.Arguments[1])
    }

    foreach ($Field in $Fields) {
        if ($Field.Find({ param($N) ($N -is [BinaryExpressionAst] -and $N.Operator -eq [TokenKind]::Join) -or ($N -is [UnaryExpressionAst] -and $N.TokenKind -eq [TokenKind]::Join) }, $true)) {
            ConvertTo-Offence 'JoinedField' $Endpoint $Field
        }
        if ($Field.Find({ param($N) $N -is [CommandAst] -and $N.GetCommandName() -eq 'Out-String' }, $true)) {
            ConvertTo-Offence 'OutStringField' $Endpoint $Field
        }
        if ($Field.Find({ param($N) $N -is [StringConstantExpressionAst] -and $Placeholders.Contains($N.Value) }, $true)) {
            ConvertTo-Offence 'PlaceholderField' $Endpoint $Field
        }
        if (Test-ContainsSerialiser $Field) {
            ConvertTo-Offence 'EmbeddedJsonField' $Endpoint $Field
        }
        if ($Field.Find({
                    param($N)
                    ($N -is [InvokeMemberExpressionAst] -and $N.Member.Extent.Text -eq 'ToString' -and $N.Arguments.Count -ge 1 -and $N.Arguments[0].Extent.Text -match '(yy|dd)' -and $N.Arguments[0].Extent.Text -notmatch $IsoFormat) -or
                    ($N -is [CommandAst] -and $N.GetCommandName() -eq 'Get-Date' -and $N.Extent.Text -match '-Format' -and $N.Extent.Text -notmatch $IsoFormat)
                }, $true)) {
            ConvertTo-Offence 'FormattedDateField' $Endpoint $Field
        }
    }
}

if ($AsAllowList) {
    $List = [ordered]@{}
    foreach ($Group in $Offences | Group-Object Rule | Sort-Object Name) {
        $List[$Group.Name] = @($Group.Group.Endpoint | Sort-Object -Unique)
    }
    return $List | ConvertTo-Json -Depth 3
}

$Offences
