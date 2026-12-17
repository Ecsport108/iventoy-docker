# Boot managers and Secure Boot certificates

[← WIMguardium](../README.md)

Windows boot managers are signed with one of two Microsoft certificates. Microsoft's 2011 Secure Boot certificates [expire in 2026](https://support.microsoft.com/help/5062710), so newer devices (and older ones after a firmware or Windows update) trust the **2023** certificate, while some older devices still trust only **2011**. A device that doesn't trust the signature refuses the file, shows something like *"Access Denied"*, and moves on to its next boot option.

Windows media carries both, and the container serves both:

| Variable | Default | Meaning |
|---|---|---|
| `BOOT_MANAGER` | `2023` | What devices get: `2023` (recommended) or `2011` |
| `FALLBACK_BOOT_MACS` | *(empty)* | MAC addresses (comma or space separated) of devices that get the other one |
| `AUTO_FALLBACK` | `false` | `true`: a device that refuses the boot manager is added to the fallback list automatically, so its next network boot gets the other one |
| `FALLBACK_EXPIRY_DAYS` | `30` | Devices added automatically drop off the list after this many days, so one updated meanwhile goes back to the default |

**How a refusal is spotted.** A boot manager that passes the firmware's signature check starts at once and asks for its boot configuration. A device that downloaded the boot manager and asked for nothing within 30 seconds refused it. The log names the device either way:

```
[pxe] 52:54:00:12:34:56: network boot, offered the 2023 boot manager
[pxe] 10.0.20.57 (52:54:00:12:34:56): Secure Boot refused the 2023 boot manager (it downloaded it and asked for nothing more)
[pxe]   it gets the 2011 boot manager from its next network boot (added to the fallback list)
```

Then just network-boot the device again. If it refuses both, its Secure Boot keys are unusual (a firmware update, or *Restore factory keys* in its setup, usually fixes that); the log says so and takes it off the list. The automatic list is `/config/boot-fallback/`, one file per device; delete a file to take a device off early.

