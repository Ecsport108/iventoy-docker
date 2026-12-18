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

## Faster WinPE download

Plain TFTP sends one block and waits for the device to acknowledge it before sending the next, which holds WinPE (about 700 MB) to a few MB/s. The [TFTP window size option](https://www.rfc-editor.org/rfc/rfc7440.html) sends a run of blocks per acknowledgement instead. The Windows boot manager uses a window when the [WDS network boot program](https://learn.microsoft.com/en-us/windows/win32/wds/windows-deployment-services-network-boot-program) (`wdsmgfw.efi`) starts it, the way a Windows Deployment Services server boots devices.

So the container offers `wdsmgfw.efi` first. It is in every Windows 11 media, signed for each certificate like the boot manager, and served in the same pairs: a device on the fallback list gets the other one of both. It asks the container where to go next and gets the answer a WDS server gives: the boot manager and its boot configuration, which sets a window of 16 blocks. In testing this loaded WinPE three to four times faster. Media without it (a custom WinPE, for example) boots the boot manager directly and loads WinPE one block at a time.

The log shows which start a device got:

```
[pxe] 52:54:00:12:34:56: network boot, offered the 2023 boot manager (WDS start, fast WinPE download)
```

If a device runs WDS's program but its boot manager then stops before asking for its boot configuration, the container gives that device the boot manager directly from its next network boot. It still installs; only its WinPE download is slower. This needs no setting:

```
[pxe] 10.0.20.57 (52:54:00:12:34:56): WDS's network boot program started the boot manager, which asked for nothing more
[pxe]   it gets the boot manager directly from its next network boot (added to the direct-boot list;
```

That list is `/config/boot-direct/`, one file per device. Its entries expire after `FALLBACK_EXPIRY_DAYS`, like the fallback list's; delete a file to try a device with the WDS start again sooner.
