Windows uses three Intune addresses when a device joins Microsoft Entra ID: the discovery URL, the terms of use URL and the compliance URL. A GCC High or DoD tenant must use the government Intune service at `manage.microsoft.us`. When these addresses point to the commercial service at `manage.microsoft.com`, every Windows Entra join fails at the Intune step with an "invalid_client" error about the MDM terms of use, and no Windows device can enroll.

Some government tenants start out with the commercial addresses, and the "Restore default MDM URLs" button in the Entra admin center does not change them.

**Remediation action**

Set the three addresses to the government Intune service:
- In CIPP, apply the **MDM Scope** standard to the tenant with remediation turned on. It writes the addresses for the tenant's own cloud.
- Or update them through Microsoft Graph: `PATCH /beta/policies/mobileDeviceManagementPolicies/0000000a-0000-0000-c000-000000000000` with the expected values shown below.

For more information, see:
- [Microsoft Intune for US Government GCC High and DoD](https://learn.microsoft.com/intune/intune-service/fundamentals/intune-govt-service-description)
- [Enable Windows automatic enrollment](https://learn.microsoft.com/intune/device-enrollment/windows/enable-automatic-mdm)
<!--- Results --->
%TestResult%
