# Software installs from firmware

[← WIMguardium](../README.md)

Many motherboards and some laptops carry a program in their firmware that Windows runs at every boot: the *Windows Platform Binary Table* (WPBT). Vendors use it to install their utilities on a clean install, for example ASUS Armoury Crate, plus MSI and Gigabyte tools. WIMguardium blocks it, so only what you (or the software stage) install arrives.

- **How.** The served answer file's `pe.cmd` gets two more lines before its final reboot. They set Windows' own switch for this, `DisableWpbtExecution`, in the new installation's registry. It's written offline, so it's in place before Windows first boots. The software stage's log confirms it (*Software installs from firmware (WPBT): blocked*).
- **Requirements.** An answer file that installs through `pe.cmd` (Schneegans generator). Installs through Windows Setup aren't changed.
- **Absolute (Computrace).** The same mechanism carries the persistence agent of anti-theft products such as Absolute. Windows won't run it on devices built here, so on fleets that rely on Absolute, install its agent another way (for example through Intune or your RMM).

