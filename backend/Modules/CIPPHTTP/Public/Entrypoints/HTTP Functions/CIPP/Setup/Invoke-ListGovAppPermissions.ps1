function Invoke-ListGovAppPermissions {
    <#
    .FUNCTIONALITY
        Entrypoint,AnyTenant
    .ROLE
        CIPP.AppSettings.Read
    .SYNOPSIS
        Compares the Azure Government app's permissions in each GCC High and DoD tenant with CIPP-SAM's.
    .DESCRIPTION
        For each government direct tenant (or the one in tenantFilter), lists the application and delegated
        permissions and directory roles CIPP-SAM has that the Azure Government app is missing there, matched
        by name against the tenant's own service principals. Permissions the cloud doesn't offer and APIs the
        tenant doesn't have are listed separately.
    #>
    [CmdletBinding()]
    param($Request, $TriggerMetadata)

    $GuidPattern = '^[0-9a-fA-F]{8}-([0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$'
    $ExpectedRoles = [ordered]@{
        '29232cdf-9323-42fd-ade2-1d097af3e4de' = 'Exchange Administrator'
        '17315797-102d-40b4-93e0-432062caca18' = 'Compliance Administrator'
    }

    # Partner Center: CIPP never calls it for government tenants.
    $NotUsedInGov = @('fa3d9a0c-3fb0-42cc-9193-47c7ecd2edbd')

    $GovAppId = Get-CIPPGovAppId
    if (-not $GovAppId) {
        return ([HttpResponseContext]@{ StatusCode = [HttpStatusCode]::BadRequest; Body = @{ Results = 'The Azure Government app is not configured. Enter its application ID first.' } })
    }

    # Single government tenant to check; all of them when empty.
    $TenantFilter = $Request.Query.tenantFilter
    try {
        $Tenants = @(foreach ($Tenant in (Get-Tenants -IncludeErrors)) {
                if ($Tenant.cloudEnvironment -in @('USGovHigh', 'USGovDoD') -and (-not $TenantFilter -or $TenantFilter -in @($Tenant.customerId, $Tenant.defaultDomainName))) { $Tenant }
            })
        $Expected = (Get-CippSamPermissions -ManifestOnly).Permissions
        $ResourceAppIds = @(foreach ($ResourceAppId in $Expected.PSObject.Properties.Name) { if ($ResourceAppId -notin $NotUsedInGov) { $ResourceAppId } })
    } catch {
        return ([HttpResponseContext]@{ StatusCode = Get-CippErrorStatusCode -ErrorRecord $_; Body = @{ Results = "Could not read the permissions to compare: $($_.Exception.Message)" } })
    }

    $Results = foreach ($Tenant in $Tenants) {
        $Row = [ordered]@{
            tenant                = $Tenant.displayName
            defaultDomainName     = $Tenant.defaultDomainName
            cloudEnvironment      = $Tenant.cloudEnvironment
            missingApplication    = [System.Collections.Generic.List[object]]::new()
            missingDelegated      = [System.Collections.Generic.List[object]]::new()
            missingRoles          = [System.Collections.Generic.List[string]]::new()
            notAvailableInCloud   = [System.Collections.Generic.List[object]]::new()
            resourcesNotInTenant  = [System.Collections.Generic.List[string]]::new()
            error                 = $null
        }
        try {
            $Client = New-GraphGetRequest -uri "https://graph.microsoft.com/v1.0/servicePrincipals(appId='$GovAppId')?`$select=id" -tenantid $Tenant.customerId -NoAuthCheck $true
            $Requests = [System.Collections.Generic.List[object]]::new()
            $Requests.Add(@{ id = 'roles'; method = 'GET'; url = "servicePrincipals/$($Client.id)/appRoleAssignments?`$top=999" })
            $Requests.Add(@{ id = 'grants'; method = 'GET'; url = "oauth2PermissionGrants?`$filter=clientId eq '$($Client.id)'" })
            $Requests.Add(@{ id = 'directoryRoles'; method = 'GET'; url = "roleManagement/directory/roleAssignments?`$filter=principalId eq '$($Client.id)'" })
            foreach ($ResourceAppId in $ResourceAppIds) {
                $Requests.Add(@{ id = $ResourceAppId; method = 'GET'; url = "servicePrincipals(appId='$ResourceAppId')?`$select=id,displayName,appRoles,publishedPermissionScopes" })
            }
            $Responses = @{}
            foreach ($Response in (New-GraphBulkRequest -Requests @($Requests) -tenantid $Tenant.customerId -NoAuthCheck $true -Version 'beta')) { $Responses[[string]$Response.id] = $Response }

            $AssignedRoleIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Assignment in @($Responses['roles'].body.value)) { $null = $AssignedRoleIds.Add("$($Assignment.resourceId)|$($Assignment.appRoleId)") }
            $GrantedScopes = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            foreach ($Grant in @($Responses['grants'].body.value)) {
                foreach ($Scope in ([string]$Grant.scope).Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries)) { $null = $GrantedScopes.Add("$($Grant.resourceId)|$Scope") }
            }
            $HeldRoles = @($Responses['directoryRoles'].body.value.roleDefinitionId)
            foreach ($RoleId in $ExpectedRoles.Keys) {
                if ($RoleId -notin $HeldRoles) { $Row.missingRoles.Add($ExpectedRoles[$RoleId]) }
            }

            foreach ($ResourceAppId in $ResourceAppIds) {
                $Wanted = $Expected.$ResourceAppId
                $Resource = $Responses[$ResourceAppId].body
                if ([int]$Responses[$ResourceAppId].status -ne 200 -or -not $Resource.id) {
                    $Row.resourcesNotInTenant.Add($ResourceAppId)
                    continue
                }
                $RoleIdByName = @{}
                foreach ($AppRole in @($Resource.appRoles)) { $RoleIdByName[[string]$AppRole.value] = $AppRole.id }
                $PublishedScopes = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Resource.publishedPermissionScopes.value), [System.StringComparer]::OrdinalIgnoreCase)

                foreach ($Permission in @($Wanted.applicationPermissions)) {
                    if (-not $Permission.value) { continue }
                    if (-not $RoleIdByName.ContainsKey([string]$Permission.value)) {
                        $Row.notAvailableInCloud.Add([pscustomobject]@{ resource = $Resource.displayName; permission = $Permission.value; type = 'Application' })
                    } elseif (-not $AssignedRoleIds.Contains("$($Resource.id)|$($RoleIdByName[[string]$Permission.value])")) {
                        $Row.missingApplication.Add([pscustomobject]@{ resource = $Resource.displayName; permission = $Permission.value })
                    }
                }
                foreach ($Permission in @($Wanted.delegatedPermissions)) {
                    if (-not $Permission.value -or $GrantedScopes.Contains("$($Resource.id)|$($Permission.value)")) { continue }
                    $Unpublished = [string]$Permission.id -notmatch $GuidPattern
                    if ($Unpublished -or $PublishedScopes.Contains([string]$Permission.value)) {
                        $Row.missingDelegated.Add([pscustomobject]@{ resource = $Resource.displayName; permission = $Permission.value; grantedByCipp = $Unpublished })
                    } else {
                        $Row.notAvailableInCloud.Add([pscustomobject]@{ resource = $Resource.displayName; permission = $Permission.value; type = 'Delegated' })
                    }
                }
            }
        } catch {
            $Row.error = "Could not check this tenant: $($_.Exception.Message)"
        }
        [pscustomobject]$Row
    }

    return ([HttpResponseContext]@{
            StatusCode = [HttpStatusCode]::OK
            Body       = @($Results)
        })
}
