# ImmyBot (several organizations)

[← WIMguardium](../README.md)

To build devices for several tenants from one container, leave the Entra enrollment package off (it belongs to a single tenant) and put your **ImmyBot provisioning package** in `/config/provisioning` (see [Provisioning packages](provisioning.md)): the one ImmyBot makes for a *New Computer Flash Drive* (see ImmyBot's [Agent Installation](https://www.immy.bot/documentation/basic-instance-management/agent-installation/) and [Computer Onboarding](https://www.immy.bot/documentation/basic-instance-management/onboarding/)). At the end of the build the package installs the ImmyBot agent, and ImmyBot orchestrates everything after that with each customer's own deployments and tasks.

- **One package for every customer.** Leave *Automatic Onboarding* off and each device waits in ImmyBot until you assign it, as ImmyBot's onboarding guide describes.
- **Don't do the work twice.** ImmyBot's onboarding also runs manufacturer driver and BIOS updates, so `OEM_DRIVERS=none` leaves those to ImmyBot. Keep the software folder to what ImmyBot shouldn't own.
- **Timing.** ImmyBot's [onboarding guide](https://www.immy.bot/documentation/basic-instance-management/onboarding/) applies the package with [`Install-ProvisioningPackage`](https://learn.microsoft.com/en-us/powershell/module/provisioning/install-provisioningpackage) during Windows setup. WIMguardium runs the same command at first logon, once the baseline is in place. The package needs internet to reach your ImmyBot instance.
- **Joining each customer's Entra tenant.** ImmyBot's **Join AzureAD** task does it per customer, with the same bulk-enrollment technique as WIMguardium's [Entra enrollment package](enrollment-package.md) ([ImmyBot FAQ](https://www.immy.bot/documentation/frequently-asked-questions/faq/)), so that package stays off.
