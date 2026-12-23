function Invoke-CippTestGenericTest012 {
    <#
    .SYNOPSIS
    Intune enrollment URLs point to the tenant's own cloud
    #>
    param($Tenant)

    $TestId = 'GenericTest012'
    $Name = 'Intune enrollment URLs point to the tenant''s own cloud'

    try {
        $Cloud = Get-CIPPTenantRequestCloud -TenantFilter $Tenant
        if ($Cloud -ceq 'Commercial') {
            Add-CippTestResult -TenantFilter $Tenant -TestId $TestId -TestType 'Devices' -Status 'Skipped' -ResultMarkdown 'This check applies only to GCC High and DoD tenants.' -Risk 'High' -Name $Name -UserImpact 'High' -ImplementationEffort 'Low' -Category 'Tenant'
            return
        }

        $Policy = @(Get-CIPPTestData -TenantFilter $Tenant -Type 'MobileDeviceManagementPolicies')[0]
        if (-not $Policy) {
            Add-CippTestResult -TenantFilter $Tenant -TestId $TestId -TestType 'Devices' -Status 'Skipped' -ResultMarkdown 'No Intune enrollment settings found in the database. Intune may not be licensed, or data collection has not run yet.' -Risk 'High' -Name $Name -UserImpact 'High' -ImplementationEffort 'Low' -Category 'Tenant'
            return
        }

        $Expected = (Get-CIPPCloudEndpoint -CloudEnvironment $Cloud).IntuneMdmUrls
        $Rows = foreach ($Setting in @(
                @{ Label = 'Discovery URL'; Field = 'discoveryUrl' }
                @{ Label = 'Terms of use URL'; Field = 'termsOfUseUrl' }
                @{ Label = 'Compliance URL'; Field = 'complianceUrl' }
            )) {
            $Current = "$($Policy.($Setting.Field))"
            [pscustomobject]@{ Label = $Setting.Label; Current = $Current; Expected = $Expected.($Setting.Field); Matches = $Current -eq $Expected.($Setting.Field) }
        }
        $Passed = -not $Rows.Where({ -not $_.Matches })

        $Markdown = [System.Text.StringBuilder]::new()
        if ($Passed) {
            $null = $Markdown.Append("The Intune enrollment URLs point to Intune for this tenant's cloud.`n`n")
        } else {
            $null = $Markdown.Append("The Intune enrollment URLs don't point to Intune for this tenant's cloud. Joining Windows devices to Microsoft Entra ID fails at the Intune step until they are corrected.`n`n")
        }
        $null = $Markdown.Append("| Setting | Current | Expected | |`n| :--- | :--- | :--- | :---: |`n")
        foreach ($Row in $Rows) {
            $Current = if ($Row.Current) { $Row.Current } else { '(empty)' }
            $null = $Markdown.Append("| $($Row.Label) | $Current | $($Row.Expected) | $(if ($Row.Matches) { '✅' } else { '❌' }) |`n")
        }

        Add-CippTestResult -TenantFilter $Tenant -TestId $TestId -TestType 'Devices' -Status $(if ($Passed) { 'Passed' } else { 'Failed' }) -ResultMarkdown $Markdown.ToString() -Risk 'High' -Name $Name -UserImpact 'High' -ImplementationEffort 'Low' -Category 'Tenant'
    } catch {
        $ErrorMessage = Get-CippException -Exception $_
        Write-LogMessage -API 'Tests' -tenant $Tenant -message "Failed to run test: $($ErrorMessage.NormalizedError)" -sev Error -LogData $ErrorMessage
        Add-CippTestResult -TenantFilter $Tenant -TestId $TestId -TestType 'Devices' -Status 'Failed' -ResultMarkdown "Test failed: $($ErrorMessage.NormalizedError)" -Risk 'High' -Name $Name -UserImpact 'High' -ImplementationEffort 'Low' -Category 'Tenant'
    }
}
