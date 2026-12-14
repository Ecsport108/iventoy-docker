# winpxe

Network installs of Windows 11 with **Secure Boot on**, using only Microsoft's own signed boot files. There's no shim and no key to enroll, and nothing changes on the device. Built and tested for **Unraid**, in the same repository as the [iVentoy image](../README.md), whose optional features it shares.

> I built this for my own use and I'm sharing it publicly in case it's useful to you. It comes with no guarantees: **use at your own discretion.**

## How it works

1. A device network-boots (UEFI). The container answers as **proxy DHCP**: your existing DHCP server still hands out the address, and the container only adds "boot `bootmgfw.efi` from me". It hands out no addresses.
2. The device downloads **Microsoft's Windows boot manager** over TFTP. Its firmware checks the signature against its own Secure Boot keys, exactly as it does for Windows on its disk.
3. The boot manager loads **WinPE** (the Windows Setup environment from your ISO) over TFTP, along with the drivers WinPE needs.
4. WinPE connects to the container's **SMB share** and installs Windows from the ISO's `install.wim`, with your answer file, drivers and first-logon payload.

All of it comes from a stock Windows ISO that you supply, or that the optional builder fetches from Microsoft. Files are copied out of the ISO; the ISO itself is never changed.

| | winpxe | iVentoy |
|---|---|---|
| Secure Boot | On, with Microsoft-signed files only | Through iVentoy's own Secure Boot modes (its ByPass mode enrolls a key on each device once) |
| License | MIT (scripts); dnsmasq, Samba, wimlib: GPL, unmodified Ubuntu packages | iVentoy Free: **non-commercial use only** |
| What it boots | Windows installs (one ISO) | Any ISO, from a menu |
| Capabilities | 5, all within Docker's default set (Samba switches users per connection); read-only root filesystem | `NET_BIND_SERVICE` only, or none with its own IP |
| Web UI | None: everything is set in the template | Yes |

## Boot managers and Secure Boot certificates

Windows boot managers are signed with one of two Microsoft certificates. Microsoft's 2011 Secure Boot certificates expire in 2026, so newer devices (and older ones after a firmware or Windows update) trust the **2023** certificate, while some older devices still trust only **2011**. A device that doesn't trust the signature refuses the file, shows something like *"Access Denied"*, and moves on to its next boot option.

The ISO carries both, and the container serves both:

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

## Install on Unraid

1. Docker tab → **Add Container** → Template URL:
   `https://raw.githubusercontent.com/Ecsport108/iventoy-docker/main/unraid/winpxe.xml`
2. **Network Type: Custom: br0** (or the interface of your build VLAN) with a **fixed IP outside your DHCP server's pool**. The container must be on the same network segment as the devices: proxy DHCP answers broadcasts.
3. Check the two paths:
   - **Appdata** `/mnt/user/appdata/winpxe`.
   - **ISO folder** with your Windows 11 ISO, named `Windows11.iso` or the only `.iso` in the folder. Read-only is fine unless you enable the [Windows ISO builder](../README.md#optional-windows-11-iso-builder-beta).
4. Apply. The first start copies WinPE and the install image out of the ISO (a few minutes); the log ends with `network boot (proxy DHCP + TFTP) running`.
5. Network-boot devices once, from the firmware's one-time boot menu (F12 or similar), and keep the disk first in the boot order.

**Ports** (on the container's own IP): 67, 4011 and 69/udp (proxy DHCP, TFTP), 445/tcp (SMB). **Capabilities:** the template drops all and adds back `NET_BIND_SERVICE` (the ports above), and `SETUID`, `SETGID`, `CHOWN` and `KILL` so the container can run its parts as their own users and stop them. That's less than Docker gives an ordinary container. Not privileged; `no-new-privileges` is set, and the root filesystem is read-only (the template mounts in-memory folders for the little that changes at run time). The proxy DHCP answers come from a small responder of this project's own (`winpxe-proxydhcp`) on plain UDP sockets, so it needs no network-administration rights (`NET_ADMIN`, `NET_RAW`): dnsmasq's DHCP mode demands those, even for proxy DHCP, so dnsmasq only does TFTP here.

## Menu or zero-touch

| Variable | Default | Meaning |
|---|---|---|
| `AUTO_INSTALL` | `menu` | `menu`: the device shows the Windows Boot Manager menu with one entry, *Install Windows (erases this computer's disk)*, and waits (no countdown) for Enter. **Esc** leaves it, back to the firmware's boot menu. `auto`: the install starts at once |

> ⚠️ **`AUTO_INSTALL=auto` wipes the disk of any device that network-boots on that network**, with no keypress. Use it only on an isolated build network or VLAN.

## The install

- **Schneegans answer files** (they build and run `pe.cmd`) run as designed: WinPE runs the answer file's own `pe.cmd`, which finds `install.wim` on the share, partitions the disk, applies Windows, adds the drivers and the `$OEM$` payload, and restarts into the new Windows.
- **Other answer files** run through Windows Setup, which installs from the share. (A network-booted WinPE makes Setup look for a Windows Deployment Services server; the container clears the boot information it reads that from, once the share is connected, so Setup runs as it does from a USB stick. Setup carries the drivers WinPE loaded into the new Windows; not yet confirmed on Intel VMD hardware.)
- **No answer file:** Windows Setup runs interactively, installing from the share.

The answer file is `autounattend.xml` in the appdata `autoinstall/` folder, or generated from your [Schneegans link](../README.md#answer-file-from-a-schneegans-generator-link). As with the iVentoy image, it is served as a copy with the additions below; your file is never changed.

**Shared with the iVentoy image**, documented in the [main README](../README.md): the [Windows ISO builder](../README.md#optional-windows-11-iso-builder-beta), [Intel RST/VMD drivers and custom injection files](../README.md#optional-windows-driver-injection-builder-beta) (here, `$WinPEDriver$` goes into WinPE and everything else onto the share), the [Entra enrollment package](../README.md#optional-entra-enrollment-package-beta), the [first-logon software stage](../README.md#software-at-first-logon) (drivers, runtimes, your software) and [blocking firmware installers](../README.md#block-software-installs-from-firmware). The variables are the same. Here, unlike iVentoy, your software folder is served from the share, not held in WinPE's memory, so large installers are fine.

## Security

- The share is **read-only**, for one user (`pxe`) with a random password generated on first start (`/config/.smb-password`). WinPE carries that password, so **any device that can network-boot from the container can read the share**: the answer file (with your local admin password) and the enrollment package. That's the same exposure as any network install server. Keep the container on a build network, and remember the enrollment token's 90-day life.
- The share answers only the container's own subnet (the one proxy DHCP reaches), speaks SMB 3 only and requires signing; no guest or anonymous access.
- Nothing is served beyond the install: no web UI, no other shares.
- **Least privilege inside the container.** Only a small supervisor and Samba (which switches to the share's user per connection) run as root. Everything that downloads, unpacks or writes `/config` runs as `nobody:users` (99:100, Unraid's usual owner for appdata), and so does the log watcher. The proxy DHCP responder and dnsmasq bind their ports and then run as `nobody`. On first start the container gives existing `/config` files to 99:100. If you turn on the Windows ISO builder, the ISO folder must be writable by 99 (Unraid's `isos` share normally is).

## Volumes

| Container path | Contents |
|---|---|
| `/config/autoinstall` | Your answer file (`autounattend.xml`) |
| `/config/injection` | The injection builder's output; `custom/` holds your own WinPE drivers and `$OEM$` files |
| `/config/software` | Your software: `software.txt` and installer files for the first-logon stage |
| `/config/provisioning` | Enrollment-package state (secret) |
| `/config/boot-fallback` | Devices given the fallback boot manager automatically |
| `/config/serve` | What is served (rebuilt as needed): `tftp/`, the `share/`, and the service settings |
| `/iso` | The Windows ISO |

## Troubleshooting

- **The device doesn't network-boot.** Is the container on the same network segment? With `PXE_LOG=full` the log shows every proxy DHCP answer and TFTP transfer; no `[proxydhcp]` line at all means the device's broadcasts don't reach the container. Only 64-bit UEFI devices are answered; others are logged once (*not a 64-bit UEFI device (legacy BIOS)*).
- **"Could not reach the install share"** in WinPE: WinPE has no driver for the network adapter (common with USB and dock adapters). Put its `.inf` driver under `injection/custom/$WinPEDriver$`.
- **The install itself:** the logs listed in the [main README](../README.md#software-at-first-logon) apply, plus `X:\Windows\Panther` in WinPE.

## Credits

Built on [dnsmasq](https://thekelleys.org.uk/dnsmasq/doc.html) (TFTP), [Samba](https://www.samba.org), [wimlib](https://wimlib.net), [hivex](https://libguestfs.org/hivex.3.html) and [osslsigncode](https://github.com/mtrojnar/osslsigncode), all as unmodified Ubuntu packages, and on the shared parts' credits in the main README.
