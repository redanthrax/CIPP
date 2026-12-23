function ConvertTo-CIPPCloudResourceAccess {
    <#
    .SYNOPSIS
        Maps saved (commercial) permission ids to the ids a government tenant's cloud uses.
    .DESCRIPTION
        Returns $null for a Commercial tenant. Otherwise returns the requiredResourceAccess with each permission
        matched by name on the tenant's own resource service principal, and the permissions that cloud does not have.
        A resource the tenant has no service principal for keeps its ids.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $RequiredResourceAccess,
        [string]$TenantFilter
    )

    if (-not $RequiredResourceAccess) { return $null }
    $TenantCloud = Get-CIPPTenantRequestCloud -TenantFilter $TenantFilter
    if ($TenantCloud -ceq 'Commercial') { return $null }

    $PermissionNames = @{}
    foreach ($Entry in (Get-Content (Join-Path $env:CIPPRootPath 'Config/PermissionsTranslator.json') -Raw | ConvertFrom-Json)) { $PermissionNames[$Entry.id] = $Entry.value }

    $Missing = [System.Collections.Generic.List[object]]::new()
    $Mapped = foreach ($Resource in @($RequiredResourceAccess)) {
        $ResourceSP = try {
            New-GraphGETRequest -uri "https://graph.microsoft.com/v1.0/servicePrincipals(appId='$($Resource.resourceAppId)')?`$select=displayName,appRoles,oauth2PermissionScopes" -tenantid $TenantFilter -NoAuthCheck $true
        } catch { $null }
        if (-not $ResourceSP) {
            $Resource
            continue
        }
        $Known = @{ Role = @{}; Scope = @{} }
        $ById = @{ Role = [System.Collections.Generic.HashSet[string]]::new(); Scope = [System.Collections.Generic.HashSet[string]]::new() }
        foreach ($Role in $ResourceSP.appRoles) { $Known.Role[$Role.value] = $Role.id; $null = $ById.Role.Add($Role.id) }
        foreach ($Scope in $ResourceSP.oauth2PermissionScopes) { $Known.Scope[$Scope.value] = $Scope.id; $null = $ById.Scope.Add($Scope.id) }

        $Access = foreach ($Permission in @($Resource.resourceAccess)) {
            $Type = [string]$Permission.type
            $Id = [string]$Permission.id
            $Name = $PermissionNames[$Id]
            if ($ById[$Type] -and $ById[$Type].Contains($Id)) {
                [pscustomobject]@{ id = $Id; type = $Type }
            } elseif ($Name -and $Known[$Type] -and $Known[$Type][$Name]) {
                [pscustomobject]@{ id = $Known[$Type][$Name]; type = $Type }
            } else {
                $Missing.Add([pscustomobject]@{ Name = $Name ?? $Id; Type = $Type; Resource = $ResourceSP.displayName ?? $Resource.resourceAppId })
            }
        }
        [pscustomobject]@{ resourceAppId = $Resource.resourceAppId; resourceAccess = @($Access) }
    }

    [pscustomobject]@{
        CloudEnvironment       = $TenantCloud
        RequiredResourceAccess = @($Mapped)
        Missing                = $Missing.ToArray()
    }
}
