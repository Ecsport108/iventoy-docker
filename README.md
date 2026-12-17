<p align="center"><img src="logo.svg" width="96" alt="WIMguardium logo"></p>

# WIMguardium

A containerized approach to deploying Windows 11 over the network that prioritizes automation and security. It uses Microsoft's own signed boot files, making it a first-party Secure Boot solution that needs no changes to out-of-the-box firmware settings (other than enabling PXE itself).

**Where it came from.** WIMguardium started as a simple iVentoy wrapper with bolted-on QoL features for unattended Windows installs. However, network installs of Windows don't need a third-party boot loader: Microsoft's own boot manager can do the job when it's staged properly. As the scope grew, and the focus shifted to compatibility and security, it became clear that a dedicated solution was warranted. So the project grew into its own install server. The name is a nod to the levitation charm and to Windows Imaging (`.wim`) files, which it lifts onto devices over the network.

## Overview

1. A device network-boots (UEFI). The container answers as **proxy DHCP**: your existing DHCP server still hands out the address, and the container only adds "boot `bootmgfw.efi` from me". It hands out no addresses.
2. The device downloads **Microsoft's Windows boot manager** over TFTP. Its firmware checks the signature against its own Secure Boot keys, exactly as it does for Windows on its disk.
3. The boot manager loads **WinPE** (the Windows Setup environment) over TFTP, along with the drivers WinPE needs.
4. WinPE connects to the container's **SMB share** and installs Windows from its `install.wim`, with your answer file, drivers and first-logon payload.

All of it comes from stock Windows 11 files that the container downloads from Microsoft and keeps current, or from an ISO you supply. Microsoft's files are never changed.

## Features

- **First-party Secure Boot.** Devices boot only Microsoft-signed files: no shim and no key enrollment. Both the 2023- and the 2011-signed boot managers are served, and a device that refuses one gets the other automatically. See [Boot managers](#boot-managers-and-secure-boot-certificates).
- **Always current.** The container downloads the current Windows 11 release from Microsoft, with every edition of the consumer or the business (Enterprise) media, so your answer file picks the edition. Windows, the Intel drivers, the answer file and the enrollment token are checked at each start (or daily) and renewed when there's something newer. See [Windows 11](#windows-11) and [Updates](#updates).
- **Bring your own files.** Use any `autounattend.xml`, serve your own Windows ISO, or serve a WinPE that runs its own deployment. See [The install](#the-install) and [Your own ISO](#your-own-iso).
- **Storage drivers for WinPE.** The current Intel RST/VMD drivers come straight from Intel, so WinPE sees NVMe disks on modern Intel machines. Add your own WinPE drivers (e.g. for a dock's network adapter) and files for the new Windows. See [Drivers for WinPE and custom files](#drivers-for-winpe-and-custom-files).
- **Entra enrollment package.** A bulk-enrollment `enroll.ppkg` that joins each device to Entra ID and Intune, renewed automatically. See [Entra enrollment package](#optional-entra-enrollment-package).
- **A baseline at first logon, then a hand-off.** Drivers (Windows Update, then the manufacturer's business tool), runtimes and your own baseline software, including Microsoft 365 Apps, are installed during the build for all users. From there, your management tools take over. See [Software at first logon](#software-at-first-logon) and [Best practices](#best-practices).
- **No vendor software from the firmware.** Programs that the firmware pushes into Windows (WPBT) are blocked. See [Software installs from firmware](#software-installs-from-firmware).

## Supported integrations

- **[Schneegans unattend generator](https://schneegans.de/windows/unattend-generator/).** Paste the generator link instead of supplying a file: the container builds your answer file and keeps it in step with your settings. See [Answer file from a Schneegans generator link](#answer-file-from-a-schneegans-generator-link).
- **[OSDCloud](https://github.com/OSDeploy/OSD).** Network-boot an OSDCloud ISO with Secure Boot on, and it deploys as it would from a USB stick. See [Example: OSDCloud](#example-osdcloud).
- **[ImmyBot](https://www.immy.bot).** Put its provisioning package in the software folder and each device hands itself to ImmyBot after the build: the recommended route for multi-tenant. See [Several organizations: ImmyBot](#several-organizations-immybot).
- **[Office Customization Tool](https://config.office.com/deploymentsettings).** Put its configuration file in the software folder and Microsoft 365 Apps installs during the build. See [Your software](#your-software).
## Install

The container needs:

- **Its own IP address on the network the devices boot on**, outside your DHCP server's pool: a `macvlan` or `ipvlan` network (or your build VLAN's interface) with a fixed IP. Proxy DHCP answers broadcasts, so the container must be on the same network segment as the devices. Not host networking: the container runs its own SMB server on port 445.
- **Volumes:** `/config` (settings, your files, the Windows files, the build caches and what is served; allow about 25 GB) and, optionally, `/iso` for [your own ISO](#your-own-iso) (read-only is fine).

```
docker network create -d macvlan -o parent=eth0 \
  --subnet 192.0.2.0/24 --gateway 192.0.2.1 buildnet

docker run -d --name wimguardium --restart unless-stopped \
  --network buildnet --ip 192.0.2.250 \
  --cap-drop=ALL --cap-add=NET_BIND_SERVICE --cap-add=SETUID --cap-add=SETGID \
  --cap-add=CHOWN --cap-add=KILL --security-opt=no-new-privileges \
  --read-only --tmpfs /run --tmpfs /tmp \
  --tmpfs /var/lib/samba --tmpfs /var/cache/samba --tmpfs /var/log/samba \
  -e PUID=1000 -e PGID=1000 \
  -v /path/to/wimguardium/config:/config \
  -v /path/to/wimguardium/iso:/iso:ro \
  ghcr.io/trelfer/wimguardium:latest
```

| Variable | Default | Meaning |
|---|---|---|
| `PUID` | `99` | User ID that owns the files in `/config`. Set it to your own user (e.g. `1000`) to edit `software.txt` and the other files without `sudo`. `99:100` is `nobody:users` on Unraid |
| `PGID` | `100` | Group ID for the same files |

The container takes over existing files when you change them. `0` (root) and the IDs of the container's own service accounts are refused.

Settings are environment variables (`-e NAME=value`), described in the sections below; there is no web UI. The first start downloads Windows from Microsoft (about 6 GB, in the background) and then serves it. The log ends with `network boot (proxy DHCP + TFTP) running`.

Network-boot devices once, from the firmware's one-time boot menu (F12 or similar), and keep the disk first in the boot order.

### Unraid

WIMguardium was built on Unraid and has a ready template: Docker tab → **Add Container** → Template URL `https://raw.githubusercontent.com/Trelfer/wimguardium/main/unraid/wimguardium.xml`. Set **Network Type** to **Custom** with your build network's interface and a fixed IP, check the two paths, and apply. The template carries the security options above.

**Ports** (on the container's own IP): 67, 4011 and 69/udp (proxy DHCP, TFTP), 445/tcp (SMB). **Capabilities:** drop all and add back `NET_BIND_SERVICE` (the ports above), and `SETUID`, `SETGID`, `CHOWN` and `KILL` so the container can run its parts as their own users and stop them. That's less than Docker gives an ordinary container. Not privileged; `no-new-privileges` is set, and the root filesystem is read-only (in-memory folders hold the little that changes at run time). The proxy DHCP answers come from a small responder of this project's own (`wimguardium-proxydhcp`) on plain UDP sockets, so it needs no network-administration rights (`NET_ADMIN`, `NET_RAW`): dnsmasq's DHCP mode demands those, even for proxy DHCP, so dnsmasq only does TFTP here.

## Boot managers and Secure Boot certificates

Windows boot managers are signed with one of two Microsoft certificates. Microsoft's 2011 Secure Boot certificates expire in 2026, so newer devices (and older ones after a firmware or Windows update) trust the **2023** certificate, while some older devices still trust only **2011**. A device that doesn't trust the signature refuses the file, shows something like *"Access Denied"*, and moves on to its next boot option.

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

## Menu or zero-touch

| Variable | Default | Meaning |
|---|---|---|
| `AUTO_INSTALL` | `menu` | `menu`: the device shows the Windows Boot Manager menu with one entry, *Install Windows (erases this computer's disk)*, and waits (no countdown) for Enter. **Esc** leaves it, back to the firmware's boot menu. `auto`: the install starts at once |

> ⚠️ **`AUTO_INSTALL=auto` wipes the disk of any device that network-boots on that network**, with no keypress. Use it only on an isolated build network or VLAN.

## The install

- **Schneegans answer files** (they build and run `pe.cmd`) run as designed: WinPE runs the answer file's own `pe.cmd`, which finds `install.wim` on the share, partitions the disk, applies Windows, adds the drivers and the `$OEM$` payload, and restarts into the new Windows.
- **Other answer files** run through Windows Setup, which installs from the share. (A network-booted WinPE makes Setup look for a Windows Deployment Services server; the container clears the boot information it reads that from, once the share is connected, so Setup runs as it does from a USB stick. Setup carries the drivers WinPE loaded into the new Windows; not yet confirmed on Intel VMD hardware.)
- **No answer file:** Windows Setup runs interactively, installing from the share.

The answer file is `autounattend.xml` in `/config/autoinstall/`, or generated from your [Schneegans link](#answer-file-from-a-schneegans-generator-link). It picks the Windows edition to install. It is served as a copy with two additions: the [software stage's](#software-at-first-logon) first-logon command and the [firmware-installer block](#software-installs-from-firmware). Your file is never changed. Your answer file usually holds a local admin password, so keep it in appdata and out of any repository.

### Answer file from a Schneegans generator link

If you build your `autounattend.xml` with Christoph Schneegans' [unattend generator](https://schneegans.de/windows/unattend-generator/), you don't have to copy the file over at all. Paste the generator link into `AUTOUNATTEND_URL`. That's the address the generator's *Bookmark selection* button gives you, and the link it writes into the file's first comment.

| Variable | Default | Meaning |
|---|---|---|
| `AUTOUNATTEND_URL` | *(empty)* | Your generator link. The container generates `/config/autoinstall/autounattend.xml` from it (replacing a hand-placed one). The link holds your local admin password, so it's never logged; mask it |

At each update check the container downloads the generator's output for your link (one request, about 66 KB) and compares it with the current file. **It only replaces the file when the output actually differs**, so an unchanged result changes nothing that is served. If the site can't be reached or returns something that isn't an answer file, the current file stays. The generator is actively maintained and tracks new Windows releases, so regenerating picks up its fixes for new Windows builds.

## Windows 11

The container keeps the files a network install needs from the current Windows 11 release, so you don't download anything by hand. Microsoft's catalog only ever serves the *current* release, so there's no release to pick, only which media.

It asks Microsoft's own Windows Update catalog for the current Windows 11 ESD, downloads it, verifies its SHA-256, and takes out what the install needs, entirely in userspace with `wimlib`: the UEFI boot files, `boot.wim` (Windows PE and Windows Setup) and `install.wim`. They go to `/config/windows`, which is replaced whole when Microsoft ships a newer build. The files are *unmodified* Microsoft files; you are responsible for your own Windows licensing.

| Variable | Default | Meaning |
|---|---|---|
| `WINDOWS_MEDIA` | `consumer` | `consumer`: Microsoft's consumer media (Home, Pro, Education, and their N and other variants). `enterprise`: Microsoft's business media (Enterprise, Pro, Education, and their variants). Changing it downloads the other media |
| `WINDOWS_LANG` | `en-us` | Media language |

`install.wim` carries every edition of its media, and your answer file picks the one to install. The share serves it as a link, not a second copy.

The download takes a while the first time (about 6 GB); it runs in the background, and the container starts serving as soon as it's done. It relies on Microsoft's Windows Update catalog, which isn't a documented interface. If a build fails, the current files stay and the log says why.

Need an ISO for a USB stick? Get it from [Microsoft](https://www.microsoft.com/software-download/windows11): WIMguardium doesn't make ISOs.

## Your own ISO

Put one `.iso` in the `/iso` folder and the container serves it instead of the files it downloads; the Windows download stays idle while it's there. Remove it to go back. Keep only one ISO in the folder. Two kinds work:

- **A Windows install ISO** (with `sources/install.wim`, `.esd` or `.swm`), e.g. one made with your own tools. Everything described here applies to it as to the downloaded files: the answer file, drivers, the enrollment package and the first-logon software stage.
- **A WinPE with a deployment of its own** (no install image), such as OSDCloud. The container serves its WinPE over the network and lets it run its own startup. It loads your [WinPE drivers](#drivers-for-winpe-and-custom-files) and the Intel storage drivers first, then runs the image's `startnet.cmd` as WinPE would. The image's own tool then decides what happens, so WIMguardium's answer file, first-logon software stage, enrollment package and firmware-installer block don't apply. (A WinPE with its own `winpeshl.ini` is served unchanged, without the extra drivers.)

Network boot itself is the same for both: proxy DHCP, Microsoft's signed boot managers with the [Secure Boot fallback](#boot-managers-and-secure-boot-certificates), and the [menu or zero-touch](#menu-or-zero-touch) start.

### Example: OSDCloud

[OSDCloud](https://www.osdcloud.com) (David Segura / Recast Software) builds a WinPE that downloads Windows from Microsoft and deploys it with the OEM's driver pack, Autopilot settings and more. You don't need it to use WIMguardium, but if you deploy with OSDCloud, WIMguardium can network-boot it with Secure Boot on:

1. Build an OSDCloud ISO the usual way, e.g.
   ```
   New-OSDCloudTemplate
   New-OSDCloudWorkspace -WorkspacePath C:\OSDCloud
   Edit-OSDCloudWinPE -StartOSDCloudGUI
   New-OSDCloudISO
   ```
2. Put `OSDCloud.iso` (from the workspace folder) in `/iso`. The log shows `serving OSDCloud.iso (its own OSDCloud deployment)`.
3. Network-boot a device: OSDCloud starts as it does from a USB stick.

Tested in a VM with Secure Boot on (2011 and 2023 certificates): an OSDCloud 26.12.14.1 zero-touch ISO network-booted, downloaded Windows 11 26H2 Pro from Microsoft, applied it, and the device started Windows setup (OOBE) from its own disk.

Good to know:
- **Only the WinPE is served.** Content kept *beside* WinPE on OSDCloud media (`OSDCloud\OS`, `OSDCloud\DriverPacks` and the like on a USB stick) isn't reachable over the network, so WinPE needs internet access and downloads Windows and driver packs from their sources. Settings that `Edit-OSDCloudWinPE` puts *inside* WinPE (the workspace's `Config` folder, e.g. Autopilot profiles) work as usual.
- **Network drivers.** OSDCloud's WinPE comes from the Windows ADK, which has fewer network drivers than the Windows Setup WinPE that WIMguardium normally serves. If OSDCloud keeps saying *"IP address not yet assigned by DHCP"*, WinPE has no driver for the network adapter. Add it to OSDCloud's WinPE (`Edit-OSDCloudWinPE -CloudDriver *` adds the common vendor network and storage packs) or to WIMguardium's [WinPE drivers](#extra-winpe-drivers): WIMguardium loads those before OSDCloud starts.
- **OSDCloud does the deployment:** it wipes and partitions the disk, applies Windows, adds drivers, and handles Autopilot, provisioning packages and OOBE its own way. WIMguardium's answer file, software stage, enrollment package and firmware-installer block aren't used.
- **Zero-touch:** `AUTO_INSTALL=auto` with an OSDCloud image that starts without asking (e.g. `Edit-OSDCloudWinPE -StartOSDCloud '-ZTI'`) wipes the disk of any device that network-boots. Use it only on a build network.

## Drivers for WinPE and custom files

On modern Intel machines, WinPE often can't see the NVMe disk until the **Intel RST/VMD storage driver** is loaded. The container **pulls the current Intel RST/VMD drivers straight from Intel's download CDN**, extracts them in userspace, and loads them into WinPE. Schneegans' `pe.cmd` also adds them to the new Windows.

For each Intel generation it covers, it resolves that generation's *current* driver via Intel's `cdrdv2` content redirect, downloads `SetupRST.exe`, and extracts the `.inf/.sys/.cat` (via `7z`, twice: the driver is a zip embedded in the installer). The files are *unmodified* Intel drivers.

| Intel page id | Covers | Driver |
|---|---|---|
| `19755` | 8th / 9th Gen | `iaStorAC` + `iaAHCIC` (SATA RAID / AHCI) |
| `19512` | 10th / 11th Gen | `iaStorAC` + `iaAHCIC` |
| `849936` | 12th–15th Gen + Core Ultra Series 1/2 | `iaStorVD` (VMD) |
| `920456` | Core Ultra Series 3 | `iaStorVD21` (VMD) |

WinPE loads every staged driver but only the one matching the booting machine binds, so stacking all generations is safe. VMD exists only on 11th-Gen-and-newer; the 8th–11th-Gen packages are the older SATA-RAID driver, relevant only if that firmware is in RAID mode. The pull relies on Intel's download redirect and the packing of `SetupRST.exe`, neither of them documented. If either changes, the build fails safe: it logs and keeps the last good set.

**Custom content** goes in `/config/injection/custom/`:
- `$WinPEDriver$\<name>\`: extra drivers for WinPE (see below).
- Anything else, e.g. `$OEM$\$$\Setup\Scripts\enroll.ppkg` (or let the [enrollment package option](#optional-entra-enrollment-package) manage that one), is served from the install share for `pe.cmd` to copy into the new Windows.

### Extra WinPE drivers

WinPE needs a network driver to reach the install share. Most onboard and common USB adapters work with WinPE's own drivers; some USB-C docks and USB Ethernet adapters don't, and WinPE stops at *"Could not reach the install share"*.

Put each extra driver, as its `.inf`, `.sys` and `.cat` files (Windows 10/11 x64), in its own subfolder: `injection/custom/$WinPEDriver$/<name>/`. The container picks them up for the next boot. Not every dock can network-boot: that depends on the laptop firmware supporting the dock's chip.

## Optional: Entra enrollment package

Set `PROVISIONING_PACKAGE=true` and the container keeps a current **`enroll.ppkg`** at `$OEM$\$$\Setup\Scripts\enroll.ppkg` in the install payload. That's a Windows provisioning package carrying a **bulk enrollment token**: applied on a new device (for example by your answer file's first-logon script), it joins the device to Microsoft Entra ID and, through MDM auto-enrollment, to Intune. Nobody has to run Windows Configuration Designer, and the token never lapses, because the container renews it.

| Variable | Default | Meaning |
|---|---|---|
| `PROVISIONING_PACKAGE` | `false` | `true` keeps a current bulk-enrollment `enroll.ppkg` in the install payload |

The token request uses the same Entra endpoint Windows Configuration Designer uses, which Microsoft doesn't document. When a renewal fails, the container keeps the current package (it stays valid until its own expiry) and says so in the log.

**One-time setup.**

1. **In your tenant**, create a dedicated **Device Enrollment Manager** account. Give it the **Cloud Device Administrator** role (Entra requires that role to create bulk tokens) and *no* tenant-wide admin role. Make sure it can sign in without MFA, and that accounts named `package_*` can too, because every built device joins as one of them. The usual setup: exclude the Cloud Device Administrator role, plus a dynamic group with the rule `user.userPrincipalName -startsWith "package_"`, from your MFA Conditional Access policies. *Users may join devices to Microsoft Entra* must include the `package_*` accounts (simplest: **All**), and the Intune MDM user scope must cover them too.
2. **Start the container with `PROVISIONING_PACKAGE=true`** and watch its log. It prints a code: open `https://microsoft.com/devicelogin`, enter the code, and sign in as the enrollment account, ideally in a private browser window. **Global Administrator sign-ins are refused**, and so is any account without Cloud Device Administrator. Missed the 15-minute window? A new code appears about every 16 minutes until someone signs in.

**After that it's automatic.** At every update check, the container:

- renews its stored sign-in. Entra hands back a new one each time, so it never goes stale as long as the container checks at least once every 90 days.
- requests a new **90-day** bulk token when the current one has 30 days or less left and builds `enroll.ppkg` from it.

You only sign in again if the stored sign-in is revoked: the account's password is reset, its sessions are revoked, it's disabled, a policy starts forcing periodic sign-in, or the container is off for more than 90 days. The log then shows a new code, and the current package keeps working meanwhile.

**Good to know.**

- **Each renewal creates a new `package_<id>@yourdomain` account** in Entra (about four a year), and devices joined with that package are registered to it. The enrollment account can't delete users. See [Clean up old package accounts](#clean-up-old-package-accounts) for a scheduled cleanup.
- **Secrets on disk:** the stored sign-in lives in `/config/provisioning/` (mode 700) and is included in your backups of `/config`. It can only create bulk tokens and join devices, not administer the tenant, which is why Global Admins are refused. The package itself carries the bulk token, so any device that can network-boot from the container can read it (see [Security](#security)).
- **How the package is built:** a `.ppkg` is a WIM. The container fills a byte-exact copy of what Windows Configuration Designer writes for *Accounts → Azure (Authority + BPRT)* and packs it with `wimlib`. Nothing else is in the package: no device name, accounts or OOBE settings.
- If you'd rather place your own `enroll.ppkg` under `injection/custom/`, leave this off. With it on, the managed package replaces a hand-placed one (the log notes it).

## Software at first logon

A freshly installed Windows reaches the sign-in screen with only its inbox drivers and none of the runtimes or software your apps need. The first-logon software stage closes that gap during the build, in this order: **drivers**, then **runtimes**, then **your software**. Everything is installed for all users. By default it installs Windows Update drivers, the manufacturer's business update tool and the supported runtimes; your software list starts empty.

The stage sets up a **baseline**: what every device needs before its first user signs in. Full post-install deployment (per-department apps, settings, ongoing updates) isn't this project's main job. The software folder can carry it, but your management tools do it better; see [Best practices](#best-practices).

### Drivers

Audio, cameras (and so Windows Hello), graphics, and sometimes touchpad or newer Wi-Fi otherwise arrive later, once Windows Update or your management tools catch up. Every driver Windows Update offers for the device (any brand) is always installed first; the settings below build on it.

| Variable | Default | Meaning |
|---|---|---|
| `OEM_DRIVERS` | `business` | `business`: the manufacturer's **business update tool** where the model supports it, run unattended for drivers, BIOS and firmware. Where none applies, the model's **OEM driver pack** if one exists. `all`: as `business`, plus the manufacturer's **consumer tool** on models no business tool supports. `none`: neither |
| `CHIP_DRIVERS` | `false` | `true`: install the chip makers' driver tools for the hardware found: **Intel Driver & Support Assistant**, **NVIDIA App**, **AMD Software** |

**Order on each device:**
1. **Windows Update** drivers.
2. **Business tool**, decided by each vendor's own support check:

   | Make | Support check | Tool (run unattended, no restart) |
   |---|---|---|
   | Dell, Alienware | system SKU in Dell's update catalog | Dell Command Update (winget); usage data off |
   | HP | HP Image Assistant reference file for the board | HP Image Assistant |
   | Lenovo | per-model update catalog (consumer models have one too) | [LSUClient](https://github.com/jantari/LSUClient) installs Lenovo's updates, BIOS included. Think models also get Lenovo System Update (winget) for later updates |

   No tool updated the device? Then the model's OEM driver pack (Dell, HP, Lenovo, Microsoft Surface, Panasonic).
3. **Consumer tool** (`OEM_DRIVERS=all`), only if no business tool supports the model: Dell SupportAssist, HP Support Assistant, Lenovo Vantage, MyASUS (laptops), ASUS Armoury Crate (ASUS boards), MSI Center, GIGABYTE @BIOS, Razer Synapse 4, Acer Care Center, Samsung Update, dynabook Support Utility, Fujitsu DeskUpdate. Most of these can't run updates unattended, so they're installed for the user (or you) to run.
4. **Chip vendor tools** (`CHIP_DRIVERS=true`) for the Intel, NVIDIA or AMD hardware present. They may replace an OEM driver with the chip maker's newer one.
5. The log lists any device still without a working driver.

**Where tools come from**, tried in this order for each tool:
1. **winget** (community repository; installed for all users).
2. **Microsoft Store**:
   - Installer-based Store apps run their current installer from the Store's own manifest.
   - MSIX apps are downloaded straight from Microsoft's Store delivery service and **provisioned for all users**. The service's download links are signed and expire, so when one stops partway (a slow connection can outlive it), the stage asks the Store for fresh links and continues from where it stopped, up to 4 tries.
   - rg-adguard is the fallback for the download links.
3. A **vendor page** read at build time for the current download link (AMD).
4. A **fixed vendor link**, only as a last resort.

Downloads outside winget and the Store are checked for a valid signature from the expected publisher before they run. The full list, with every package ID and match rule, is [`wimguardium-software.json`](wimguardium/software/wimguardium-software.json); pull requests for more vendors are welcome.

### Runtimes

The foundation most software expects, so its installers don't stop to fetch prerequisites or fail without them.

| Variable | Default | Meaning |
|---|---|---|
| `RUNTIMES` | `supported` | `supported`: runtimes their makers still support. `all`: also older runtimes that older software may need. `none`: no runtimes |

| | `supported` | added by `all` |
|---|---|---|
| Visual C++ | 2015 and later (x64, x86; ARM64 on ARM devices) | 2005, 2008, 2010, 2012, 2013 (x64, x86) |
| .NET | every release Microsoft still supports (today 10 and 11): Desktop Runtime x64 and x86, ASP.NET Core Runtime | every retired release back to 3.1 |
| .NET Framework | 3.5 (includes 2.0 and 3.0; 4.8.1 is built into Windows 11) | |
| Java | Eclipse Temurin JRE for every LTS release Adoptium ships (today 8, 11, 17, 21, 25) | |
| Other | | DirectX 9 End-User Runtime (June 2010), Visual Studio Tools for Office runtime |

- **Side by side.** Everything `all` adds installs next to the newer runtimes and replaces none of them: each Visual C++ year, each .NET release and DirectX 9 are separate runtimes, and the Visual Studio Tools for Office runtime is only used by Office add-ins built on it.
- **Never stale.** The .NET releases come from Microsoft's own release catalog and the Java releases from Adoptium's, both read at build time. So a new .NET or Java LTS is picked up, and a retired .NET moves from `supported` to `all`, without a container update.
- **Sources.** winget first. The fallbacks are Microsoft's version-agnostic links (Visual C++), Microsoft's .NET catalog links (SHA-512 checked; also the only source for the x86 Desktop Runtime) and Adoptium's latest-installer link (Java). .NET Framework 3.5 is a Windows feature whose files come from Windows Update.
- **Java on the PATH.** Each Temurin JRE installs side by side; the log shows which `java` the PATH finds.
- **Out of support means unpatched.** Most of what `all` adds gets no more security fixes. Use it when your software needs them, and patch what you install either way (NinjaOne, Intune or similar). The JREs and .NET also need ongoing updates.

### Your software

`/config/software` is where you add anything the stage doesn't cover. On first start the container creates `software.txt` there with commented examples. It installs nothing until you uncomment or add a line (a `#` at the start of a line or after a space begins a comment):

```
winget:7zip.7zip                               # winget package: the current version every build
winget:Vendor.App | /S                         # ...with your own installer switches
store:9WZDNCRFJ3PZ                             # Microsoft Store product ID (Company Portal)
https://example.com/download/latest/agent.msi  # download link (must carry a valid signature)
https://example.com/download/latest/setup.exe | /S
LineOfBusinessApp.msi | PROPERTY=value         # a file in this folder: sets its order and switches
office:Configuration.xml                       # Microsoft 365 Apps / Office (see below)
```

- **Dropped installers.** Any `.msi`, `.exe`, `.msix` or `.appx` in the folder installs too, after the listed lines, in name order (prefix names with `01-`, `02-` to set it). A `.mst` with the same name as an `.msi` is applied to it.
- **Provisioning packages.** A `.ppkg` in the folder, such as an RMM's onboarding package, is applied with Windows' `Install-ProvisioningPackage` (no prompts) **after everything else in the folder**, so the tool it hands over to takes over from a finished baseline. Its log is kept in `C:\ProgramData\Build\ppkg-<name>`. For ImmyBot, see [Several organizations: ImmyBot](#several-organizations-immybot). The [Entra enrollment package](#optional-entra-enrollment-package) has its own place and doesn't go here.
- **Silent switches.** MSI installs silently by itself. For an EXE, the switches are detected from the installer technology: WiX Burn, Inno Setup, NSIS, InstallShield and Advanced Installer. Give them after `|` for anything else; unrecognised EXEs are skipped with a note in the log. Squirrel installers install for one user only, so they're skipped.
- **Safety.** Every installer gets 30 minutes. One that waits on a hidden prompt is stopped so the build carries on. Downloads must carry a valid digital signature. Files you drop in the folder install even if unsigned, with a warning in the log.
- **Prefer winget and links over files.** They fetch the current version at build time, while a dropped file is frozen at whatever you put there. The folder is served from the install share, so large installers are fine.
- **Microsoft 365 Apps / Office.** Build a configuration with Microsoft's [Office Customization Tool](https://config.office.com/deploymentsettings), export it, and put the `.xml` in the folder. Any file name works, and so does a file written by hand or by another tool: a file whose root element is `<Configuration>` is treated as an Office configuration. It installs with the dropped files (name order), or name it in the list as `office:<file>.xml` to choose when. At first logon the stage downloads the Office Deployment Tool's `setup.exe` from Microsoft's Office CDN (`officecdn.microsoft.com`, always the current version), checks that Microsoft signed it, and runs `setup.exe /configure` with your file, unchanged; Office itself downloads from Microsoft (2–3 GB) unless your file names a `SourcePath`. Up to 2 hours. The Office Deployment Tool itself judges the file: when it fails, the build log shows its exit code and its own logs are kept in `C:\ProgramData\Build\Office`. To check a file before a build, import it in the customization tool. The container log also describes each configuration file and warns when it would show Office setup's window (set the installation display to **Off**), doesn't accept the license terms for users, or installs from a path devices must reach. Deploy Office from one place: if Intune or your RMM also deploys Microsoft 365 Apps, pick one.
- **Ninite** isn't supported directly. The free version is licensed for home use only and waits for a click when it finishes. A Ninite Pro installer works as a dropped file with `| /silent .`, and nearly everything Ninite offers is also on winget.

### How the stage works

- **Where it runs.** The container serves `wimguardium-software.ps1`, its catalog and your software folder with the install (they land in `C:\Windows\Setup\Scripts` and `C:\Windows\Setup\Software`). It also inserts a call to the script as the **first** of the served answer file's FirstLogon commands. So it finishes before your own first-logon steps, such as enrollment and the final restart. Your file is never changed.
- **Requirements.** An answer file with FirstLogon commands. Schneegans files have them, and with auto-logon they run unattended. Without them the stage doesn't run.
- **Never fails a build, never restarts mid-way.** Every step logs and moves on. Updates that need a restart (BIOS, firmware) finish at the build's own final restart. Without internet only the installers in your software folder run.
- **Time.** Installing the OSD module takes about 3 minutes, and the Windows Update sweep about 5–20. Vendor tools add roughly 10–30 more, including BIOS. `RUNTIMES=all` adds about 50 installs and, in testing, about 1 h 40 min (the DirectX web setup alone about 25 min, .NET Framework 3.5 about 15); `supported` is much shorter.
- **Always the latest.** Everything is downloaded on the device at build time, so a change in any of it reaches your builds untested.

**Tested so far** (in a VM, every setting on): the firmware install block, Windows Update, the unknown-make path, a winget install for all users (Intel Driver & Support Assistant) and a Store app provisioned for all users (Samsung Update), every runtime in `RUNTIMES=all` (Visual C++ 2005 to 2015+, .NET Framework 3.5, VSTO, DirectX, .NET 3.1 to 11 including 32-bit and ASP.NET Core, Java 8 to 25), and each kind of software-list entry (winget, Store, a signed MSI link, a dropped NSIS EXE, an Office configuration file). The Dell, HP and Lenovo paths, the other consumer and chip tools, and the vendor-page download (AMD) still need real hardware, and a provisioning package in the software folder (ImmyBot) still needs a real ImmyBot instance; this section will say so as each one is confirmed.

Log: `C:\ProgramData\Build\Software.log` on the built device (Dell Command Update also writes `DellCommandUpdate.log` there, and each MSI a `msi-<name>.log`). Progress also shows in the console window during the auto-logon.

## Software installs from firmware

Many motherboards and some laptops carry a program in their firmware that Windows runs at every boot: the *Windows Platform Binary Table* (WPBT). Vendors use it to install their utilities on a clean install, for example ASUS Armoury Crate, plus MSI and Gigabyte tools. WIMguardium blocks it, so only what you (or the software stage) install arrives.

- **How.** The served answer file's `pe.cmd` gets two more lines before its final reboot. They set Windows' own switch for this, `DisableWpbtExecution`, in the new installation's registry. It's written offline, so it's in place before Windows first boots. The software stage's log confirms it (*Software installs from firmware (WPBT): blocked*).
- **Requirements.** An answer file that installs through `pe.cmd` (Schneegans generator). Installs through Windows Setup aren't changed.
- **Absolute (Computrace).** The same mechanism carries the persistence agent of anti-theft products such as Absolute. Windows won't run it on devices built here, so on fleets that rely on Absolute, install its agent another way (for example through Intune or your RMM).

## Best practices

### A baseline, not full deployment

WIMguardium's job ends at a clean, current, managed device: Windows installed, drivers and runtimes in place, and handed to your management tools. Full post-install deployment isn't its main job. The [software folder](#your-software) can get you there, but it's meant to set up your **baseline**: what every device needs before its first user signs in, such as your RMM or security agent. Everything in it reaches every device, and it installs once: WIMguardium doesn't update it afterwards. Apps that differ by department, customer or user, and keeping everything patched, belong in your management tools.

### One organization: Entra and Intune

Turn on the [Entra enrollment package](#optional-entra-enrollment-package) so each device joins Entra ID and Intune during the build, then let Intune do the rest. Dynamic groups (by department, location or device type) target apps, policies, Wi-Fi, BitLocker and your RMM agent. WIMguardium serves the same baseline to every device and knows nothing about departments, so keep that logic in Intune and Entra.

### Several organizations: ImmyBot

To build devices for several tenants from one container, leave the Entra enrollment package off (it belongs to a single tenant) and put your **ImmyBot provisioning package** in the software folder. In ImmyBot: *ImmyBot Agent Download* → *New Computer Flash Drive* → *Download PPKG*. At the end of the software stage the package installs the ImmyBot agent, and ImmyBot orchestrates everything after that with each customer's own deployments and tasks.

- **One package for every customer.** With *Automatic Onboarding* off, new devices wait under **New Computers** in ImmyBot until you pick the customer and primary user, then onboard. With it on, they onboard into the package's tenant straight away.
- **Don't do the work twice.** ImmyBot's onboarding also runs manufacturer driver and BIOS updates, so `OEM_DRIVERS=none` leaves those to ImmyBot. Keep the software folder to what ImmyBot shouldn't own.
- **Timing.** ImmyBot documents applying the package during Windows setup (OOBE). WIMguardium applies it at first logon with `Install-ProvisioningPackage`, which Windows supports at any time; the package needs internet to reach your ImmyBot instance.

### Prefer winget, Store IDs and links over files

In `software.txt`, a `winget:` or `store:` entry, or a link that always serves the latest version, installs the current release at every build. A file dropped in the folder is frozen at the version you put there until you replace it. Use files only for what has no public source (line-of-business apps, a licensed installer, a provisioning package).

### Clean up old package accounts

With the [Entra enrollment package](#optional-entra-enrollment-package) on, each 90-day token creates a new `package_<id>@yourdomain` account. An account older than 90 days belongs to an expired token, so no device can join with it any more. Microsoft documents deleting the account as the way to revoke a package early; it doesn't document any effect on devices already joined with it. Deleted users can be restored for 30 days, so try it on one old account first.

Deleting users needs more than the enrollment account has, so run the cleanup outside the container, for example as a scheduled **Azure Automation** runbook. Give the automation account a managed identity with the Microsoft Graph application permission `User.ReadWrite.All` (it can change any non-admin user, so keep the automation account locked down) and the `Microsoft.Graph.Authentication` and `Microsoft.Graph.Users` modules:

```powershell
Connect-MgGraph -Identity -NoWelcome
$cutoff = (Get-Date).ToUniversalTime().AddDays(-100)   # tokens last 90 days; 10 days' margin
Get-MgUser -Filter "startswith(userPrincipalName,'package_')" -All -Property Id,UserPrincipalName,CreatedDateTime |
    Where-Object { $_.UserPrincipalName -match '^package_[0-9a-f-]{36}@' -and $_.CreatedDateTime -lt $cutoff } |
    ForEach-Object { Remove-MgUser -UserId $_.Id; "deleted $($_.UserPrincipalName) (created $($_.CreatedDateTime))" }
```

The current account is always younger than 90 days, so the cleanup never touches the package your builds use.

## Updates

The container is a thin **orchestrator**: the image holds scripts and standard Ubuntu packages, and no Windows media. Anything that changes with Windows releases (Windows itself, Intel drivers, the answer file, the enrollment token) is fetched or renewed by the container itself. The image on `ghcr.io` is rebuilt weekly with current Ubuntu packages; pull `:latest` and recreate the container to update it, by hand or with your usual update tool.

`AUTO_UPDATE_SCHEDULE` controls when the container checks for a newer Windows build, Intel drivers, answer file and enrollment token:

| Value | Behavior |
|---|---|
| *(empty, default)* | Check once at container start. Ideal if the container restarts nightly (e.g. for a backup job) |
| `0030` (an `HHMM` time) | Check at start **and** daily at that local time (here 12:30 AM). For containers that stay up for weeks |

Every check is a no-op when nothing is newer, so it's safe to run often. Whatever is newer reaches your next builds as soon as it's fetched.

## Security

- The share is **read-only**, for one user (`pxe`) with a random password generated on first start (`/config/.smb-password`). WinPE carries that password, so **any device that can network-boot from the container can read the share**: the answer file (with your local admin password), the enrollment package and your software folder (an RMM's provisioning package may carry its install key). That's the same exposure as any network install server. Keep the container on a build network, and remember the enrollment token's 90-day life.
- The share answers only the container's own subnet (the one proxy DHCP reaches), speaks SMB 3 only and requires signing; no guest or anonymous access.
- Nothing is served beyond the install: no web UI, no other shares.
- **Least privilege inside the container.** Only a small supervisor and Samba (which switches to the share's user per connection) run as root. Everything that downloads, unpacks or writes `/config` runs as `PUID:PGID` (default 99:100), and so does the log watcher. The proxy DHCP responder and dnsmasq bind their ports and then run as `nobody`. On start the container gives `/config` files to `PUID:PGID`.

## Volumes

| Container path | Contents |
|---|---|
| `/config/autoinstall` | Your answer file (`autounattend.xml`) |
| `/config/injection` | The driver and custom-file build; `custom/` holds your own WinPE drivers and `$OEM$` files |
| `/config/software` | Your software: `software.txt` and installer files for the first-logon stage |
| `/config/provisioning` | Enrollment-package state (secret) |
| `/config/boot-fallback` | Devices given the fallback boot manager automatically |
| `/config/serve` | What is served (rebuilt as needed): `tftp/`, the `share/`, and the service settings |
| `/config/windows` | The Windows files the container downloads (`boot.wim`, `install.wim`, boot files) |
| `/iso` | Optional: your own ISO, served instead |

## Troubleshooting

- **The device doesn't network-boot.** Is the container on the same network segment? With `PXE_LOG=full` the log shows every proxy DHCP answer and TFTP transfer; no `[proxydhcp]` line at all means the device's broadcasts don't reach the container. Only 64-bit UEFI devices are answered; others are logged once (*not a 64-bit UEFI device (legacy BIOS)*).
- **"Access Denied" or the device skips network boot:** see [Boot managers and Secure Boot certificates](#boot-managers-and-secure-boot-certificates).
- **"Could not reach the install share"** in WinPE: WinPE has no driver for the network adapter (common with USB and dock adapters). See [Extra WinPE drivers](#extra-winpe-drivers).
- **The install itself:** `X:\Windows\Panther` in WinPE; on the built device, `C:\Windows\Panther\setupact.log` and the logs in `C:\ProgramData\Build`.

## Building it yourself

The image carries no Windows media and no version pins, so there are no build args. From the repository root:

```
docker build -t wimguardium .
```

| Path | What's in it |
|---|---|
| `Dockerfile` | The image. |
| `wimguardium/` | Everything in it: the start-up script (`wimguardium-entrypoint`), the serving setup (`wimguardium-stage`), the proxy DHCP responder (`wimguardium-proxydhcp`), the network-boot log reader (`wimguardium-watch`), the builders for Windows (`winmedia-build`), drivers and custom files (`winject-build`) and the enrollment package (`ppkg-build`), the served answer-file copy (`answerfile-build`), and `software/` (the first-logon software stage). |
| `unraid/` | The Unraid template (`wimguardium.xml`). Its URL is fixed, because installed templates update from it. |
| `test/` | Checks that CI runs. `bash test/answerfile/run.sh` checks `answerfile-build` locally (needs `xmlstarlet`). |

## Credits

Built on [dnsmasq](https://thekelleys.org.uk/dnsmasq/doc.html) (TFTP), [Samba](https://www.samba.org), [wimlib](https://wimlib.net), [hivex](https://libguestfs.org/hivex.3.html) and [osslsigncode](https://github.com/mtrojnar/osslsigncode), all as unmodified Ubuntu packages.

The first-logon stage uses these projects at build time (none of their code is in this repository or the image; credit for the work goes to them):
- [OSD PowerShell module](https://github.com/OSDeploy/OSD) (the engine behind OSDCloud), David Segura / Recast Software and contributors, GPL-3.0: Windows Update drivers, Dell and HP support checks, HP Image Assistant, OEM driver packs.
- [LSUClient](https://github.com/jantari/LSUClient), jantari, MIT: Lenovo updates.
- [Get-MSStoreInstaller](https://www.powershellgallery.com/packages/Get-MSStoreInstaller), MIT: Microsoft Store download links.
- [OEMScout](https://github.com/consigcody94/OEMScout), consigcody94, MIT: the approach for the vendor support checks. A young project worth watching for deeper integration later.

Answer files: Christoph Schneegans' [unattend generator](https://schneegans.de/windows/unattend-generator/). And thanks to [iVentoy](https://www.iventoy.com), where this project began.

## License

MIT (see [LICENSE](LICENSE)) for this project's own scripts. dnsmasq, Samba, wimlib and the other tools in the image are unmodified Ubuntu packages under their own licenses.
