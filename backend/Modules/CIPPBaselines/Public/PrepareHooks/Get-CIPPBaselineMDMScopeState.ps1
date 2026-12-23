function Get-CIPPBaselineMDMScopeState {
    <#
    .SYNOPSIS
        Prepare hook for MDMScope: the Intune MDM enrollment policy's URLs and user scope.
    .DESCRIPTION
        Grades the three Intune URLs for the tenant's cloud plus the appliesTo scope, and - only in
        'selected' scope - whether the configured custom group is among the included
        groups. The cache carries includedGroups expanded to display names for exactly this
        check.
    .FUNCTIONALITY
        Internal
    #>
    [CmdletBinding()]
    param(
        $Item,
        $TenantFilter
    )

    $Policy = @(Get-CIPPBaselineCacheRows -TenantFilter $TenantFilter -Type 'MobileDeviceManagementPolicies') | Select-Object -First 1
    if (-not $Policy) { return @{ Current = $null } }

    $AppliesTo = "$($Item.Variables.appliesTo.value ?? $Item.Variables.appliesTo)"
    if ($AppliesTo -notin @('all', 'none', 'selected')) { return @{ Current = $null; ConfigError = $true } }
    $CustomGroup = "$($Item.Variables.customGroup)"
    if ($AppliesTo -eq 'selected' -and [string]::IsNullOrWhiteSpace($CustomGroup)) { return @{ Current = $null; ConfigError = $true } }

    $MdmUrls = (Get-CIPPCloudEndpoint -CloudEnvironment (Get-CIPPTenantRequestCloud -TenantFilter $TenantFilter)).IntuneMdmUrls
    $Expected = [PSCustomObject]@{
        termsOfUseUrl = $MdmUrls.termsOfUseUrl
        discoveryUrl  = $MdmUrls.discoveryUrl
        complianceUrl = $MdmUrls.complianceUrl
        appliesTo     = $AppliesTo
    }
    $Current = [PSCustomObject]@{
        termsOfUseUrl = "$($Policy.termsOfUseUrl)"
        discoveryUrl  = "$($Policy.discoveryUrl)"
        complianceUrl = "$($Policy.complianceUrl)"
        appliesTo     = "$($Policy.appliesTo)"
    }
    if ($AppliesTo -eq 'selected') {
        $Expected | Add-Member -NotePropertyName 'customGroupIncluded' -NotePropertyValue $true
        $Current | Add-Member -NotePropertyName 'customGroupIncluded' -NotePropertyValue ([bool](@($Policy.includedGroups.displayName) -contains $CustomGroup))
    }

    @{ Expected = $Expected; Current = $Current }
}
