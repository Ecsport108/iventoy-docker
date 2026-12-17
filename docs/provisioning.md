# Provisioning packages

[← WIMguardium](../README.md)

`/config/provisioning` holds the Windows provisioning packages (`.ppkg`) that hand each device to your management tools once its baseline is in place: an RMM's onboarding package such as [ImmyBot's](immybot.md), a package you made with [Windows Configuration Designer](https://learn.microsoft.com/en-us/windows/configuration/provisioning-packages/provisioning-packages), and the [Entra enrollment package](enrollment-package.md) the container keeps current there when `PROVISIONING_PACKAGE=true` (`entra-enrollment.ppkg`).

At first logon, after drivers, runtimes and [your software](software.md), each package is applied with Windows' [`Install-ProvisioningPackage`](https://learn.microsoft.com/en-us/powershell/module/provisioning/install-provisioningpackage), without prompts:

1. **The Entra enrollment package first.** WIMguardium then waits for the Entra join (up to 5 minutes) and logs it. A device that's already joined skips it.
2. **The rest in name order** (prefix names with `01-`, `02-` to set it).
3. **Each package is deleted from the device once applied.** Packages carry an enrollment token or an install key, so none stays on the disk.

Each package's own log is kept in `C:\ProgramData\Build\ppkg-<name>`, and the build log (`C:\ProgramData\Build\Software.log`) records every step.

- **Requirements.** An answer file with FirstLogon commands, as for [your software](software.md#how-the-stage-works).
- **Let WIMguardium apply them.** If your answer file applies a provisioning package itself, each would be applied twice; the container log warns when it finds one, so you can remove that step.
- **Readable from the network.** Like the rest of the install share, the folder can be read by any device that can network-boot from the container (see [Security](../README.md#security)).
