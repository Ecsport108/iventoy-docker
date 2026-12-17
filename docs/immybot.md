# ImmyBot (several organizations)

[← WIMguardium](../README.md)

To build devices for several tenants from one container, leave the Entra enrollment package off (it belongs to a single tenant) and put your **ImmyBot provisioning package** in the software folder: the one ImmyBot makes for a *New Computer Flash Drive* (see ImmyBot's [Agent Installation](https://www.immy.bot/documentation/basic-instance-management/agent-installation/) and [Computer Onboarding](https://www.immy.bot/documentation/basic-instance-management/onboarding/)). At the end of the software stage the package installs the ImmyBot agent, and ImmyBot orchestrates everything after that with each customer's own deployments and tasks.

- **One package for every customer.** Leave *Automatic Onboarding* off and each device waits in ImmyBot until you assign it, as ImmyBot's onboarding guide describes.
- **Don't do the work twice.** ImmyBot's onboarding also runs manufacturer driver and BIOS updates, so `OEM_DRIVERS=none` leaves those to ImmyBot. Keep the software folder to what ImmyBot shouldn't own.
- **Timing.** ImmyBot documents applying the package during Windows setup (OOBE). WIMguardium applies it at first logon with [`Install-ProvisioningPackage`](https://learn.microsoft.com/en-us/powershell/module/provisioning/install-provisioningpackage), which Windows supports at any time; the package needs internet to reach your ImmyBot instance. Not yet tested against a real ImmyBot instance.

