# Entra enrollment package

[← WIMguardium](../README.md)

Set `PROVISIONING_PACKAGE=true` and the container keeps a current **`entra-enrollment.ppkg`** in `/config/provisioning`. That's a Windows provisioning package carrying a **bulk enrollment token**: at first logon, once the baseline is in place, WIMguardium applies it **first among your [provisioning packages](provisioning.md)**, confirms the device joined Microsoft Entra ID and, through MDM auto-enrollment, Intune, and deletes it from the device. Your answer file needs FirstLogon commands for that, and no enrollment step of its own. Nobody has to run Windows Configuration Designer, and the token never lapses, because the container renews it.

**For one organization.** The package joins devices to a single tenant. To build for several organizations, leave it off and let ImmyBot join each device to its customer's tenant with its **Join AzureAD** task (see [ImmyBot](immybot.md)).

| Variable | Default | Meaning |
|---|---|---|
| `PROVISIONING_PACKAGE` | `false` | `true` keeps a current bulk-enrollment `entra-enrollment.ppkg` in `/config/provisioning` |

The token request is the one Windows Configuration Designer makes. Renewal is fail-safe: if it fails, the container keeps the current package (it stays valid until its own expiry) and says so in the log.

**One-time setup.**

1. **In your tenant**, meet Microsoft's prerequisites in [Bulk enrollment for Windows devices](https://learn.microsoft.com/en-us/intune/device-enrollment/windows/create-bulk-package): automatic enrollment, the MDM user scope, and an MFA exclusion for the `package_*` accounts that devices join as (a dynamic group with the rule `user.userPrincipalName -startsWith "package_"` makes that easy). *Users may join devices to Microsoft Entra* must include those accounts too. For the container's sign-in, create a dedicated [Device Enrollment Manager](https://learn.microsoft.com/en-us/intune/device-enrollment/setup-enrollment-manager) account with the **Cloud Device Administrator** role and *no* tenant-wide admin role, and exclude it from MFA as well. It needs an Intune licence ([Microsoft](https://learn.microsoft.com/en-us/intune/device-enrollment/setup-enrollment-manager): a user or device licence): **Microsoft Intune Plan 1 Device** covers it at minimal cost.
2. **Start the container with `PROVISIONING_PACKAGE=true`** and watch its log. It prints a code: open `https://microsoft.com/devicelogin`, enter the code, and sign in as the enrollment account, ideally in a private browser window. **Global Administrator sign-ins are refused**, and so is any account without Cloud Device Administrator. Missed the 15-minute window? A new code appears about every 16 minutes until someone signs in.

**After that it's automatic.** At every update check, the container:

- renews its stored sign-in. Entra hands back a new one each time, so it never goes stale as long as the container checks at least once every 90 days.
- requests a new **90-day** bulk token when the current one has 30 days or less left and builds `entra-enrollment.ppkg` from it.

You only sign in again if the stored sign-in is revoked: the account's password is reset, its sessions are revoked, it's disabled, a policy starts forcing periodic sign-in, or the container is off for more than 90 days. The log then shows a new code, and the current package keeps working meanwhile.

**Good to know.**

- **Each renewal creates a new `package_<id>@yourdomain` account** in Entra (about four a year), and devices joined with that package are registered to it. The enrollment account can't delete users. See [Clean up old package accounts](#clean-up-old-package-accounts) for a scheduled cleanup.
- **Secrets on disk:** the stored sign-in lives in `/config/entra/` (mode 700) and is included in your backups of `/config`. It can only create bulk tokens and join devices, not administer the tenant, which is why Global Admins are refused. The package itself carries the bulk token, so any device that can network-boot from the container can read it (see [Security](../README.md#security)); built devices delete it once applied.
- **How the package is built:** a `.ppkg` is a WIM. The container fills a byte-exact copy of what Windows Configuration Designer writes for *Accounts → Azure (Authority + BPRT)* and packs it with `wimlib`. Nothing else is in the package: no device name, accounts or OOBE settings.
- **Your own enrollment package instead?** Leave this off and drop it in `/config/provisioning` under any name.

## Clean up old package accounts

With the enrollment package on, each 90-day token creates a new `package_<id>@yourdomain` account. An account older than 90 days belongs to an expired token, so no device can join with it any more. Deleting it is also how Microsoft [revokes a package early](https://learn.microsoft.com/en-us/intune/device-enrollment/windows/create-bulk-package). Devices already joined keep working: they sign in and are managed with their own device identity, not the account that enrolled them. [Set each device's primary user](https://learn.microsoft.com/en-us/intune/device-management/inventory-and-status/find-primary-user) when it's handed out; that also makes the user, not the `package_` account, the device's owner in Entra. Deleted users [can be restored for 30 days](https://learn.microsoft.com/en-us/entra/fundamentals/users-restore).

Deleting users needs more than the enrollment account has, so run the cleanup outside the container, for example as a scheduled **Azure Automation** runbook. Give the automation account a [managed identity](https://learn.microsoft.com/en-us/azure/automation/enable-managed-identity-for-automation) with the Microsoft Graph application permission `User.ReadWrite.All` (it can change any non-admin user, so keep the automation account locked down) and the `Microsoft.Graph.Authentication` and `Microsoft.Graph.Users` modules:

```powershell
Connect-MgGraph -Identity -NoWelcome
$cutoff = (Get-Date).ToUniversalTime().AddDays(-100)   # tokens last 90 days; 10 days' margin
Get-MgUser -Filter "startswith(userPrincipalName,'package_')" -All -Property Id,UserPrincipalName,CreatedDateTime |
    Where-Object { $_.UserPrincipalName -match '^package_[0-9a-f-]{36}@' -and $_.CreatedDateTime -lt $cutoff } |
    ForEach-Object { Remove-MgUser -UserId $_.Id; "deleted $($_.UserPrincipalName) (created $($_.CreatedDateTime))" }
```

The current account is always younger than 90 days, so the cleanup never touches the package your builds use.

