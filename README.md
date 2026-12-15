<p align="center"><img src="logo.svg" width="96" alt="WIMguardium logo"></p>

# WIMguardium

Network installs of Windows 11 with **Secure Boot on**, using only Microsoft's own signed boot files. There's no shim and no key to enroll, and nothing changes on the device. Built and tested for **Unraid**; it should run on any Linux Docker host.

> I built this for my own use and I'm sharing it publicly in case it's useful to you. It comes with no guarantees: **use at your own discretion.**

**Where it came from.** WIMguardium started as `iventoy-docker`, a hardened container for the iVentoy PXE server. Getting iVentoy to install Windows unattended needed more and more of its own pieces: an ISO builder, driver injection, an answer-file copy, an enrollment package, and a first-logon software stage. Then it turned out a network install with Secure Boot on needs no third-party boot loader at all. Microsoft's own boot manager does the job. So the project grew into its own install server, built around **first-party Secure Boot**, and iVentoy is no longer part of it. The name is a nod to the levitation charm and to Windows Imaging (`.wim`) files, which it lifts onto devices over the network.

## How it works

1. A device network-boots (UEFI). The container answers as **proxy DHCP**: your existing DHCP server still hands out the address, and the container only adds "boot `bootmgfw.efi` from me". It hands out no addresses.
2. The device downloads **Microsoft's Windows boot manager** over TFTP. Its firmware checks the signature against its own Secure Boot keys, exactly as it does for Windows on its disk.
3. The boot manager loads **WinPE** (the Windows Setup environment from your ISO) over TFTP, along with the drivers WinPE needs.
4. WinPE connects to the container's **SMB share** and installs Windows from the ISO's `install.wim`, with your answer file, drivers and first-logon payload.

All of it comes from a stock Windows ISO that you supply, or that the optional builder fetches from Microsoft. Files are copied out of the ISO; the ISO itself is never changed.

| | |
|---|---|
| Secure Boot | On, with Microsoft-signed files only: no shim, no key enrollment |
| License | MIT (scripts); dnsmasq, Samba, wimlib and the other tools are unmodified Ubuntu packages under their own licenses |
| What it boots | Windows installs, from one ISO |
| Capabilities | 5, all within Docker's default set (Samba switches users per connection); read-only root filesystem; not privileged |
| Web UI | None: everything is set in the template |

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
   `https://raw.githubusercontent.com/Ecsport108/wimguardium/main/unraid/wimguardium.xml`
2. **Network Type: Custom: br0** (or the interface of your build VLAN) with a **fixed IP outside your DHCP server's pool**. The container must be on the same network segment as the devices: proxy DHCP answers broadcasts.
3. Check the two paths:
   - **Appdata** `/mnt/user/appdata/wimguardium`.
   - **ISO folder** with your Windows 11 ISO, named `Windows11.iso` or the only `.iso` in the folder. Read-only is fine unless you enable the [Windows ISO builder](#optional-windows-11-iso-builder-beta).
4. Apply. The first start copies WinPE and the install image out of the ISO (a few minutes); the log ends with `network boot (proxy DHCP + TFTP) running`.
5. Network-boot devices once, from the firmware's one-time boot menu (F12 or similar), and keep the disk first in the boot order.

**Ports** (on the container's own IP): 67, 4011 and 69/udp (proxy DHCP, TFTP), 445/tcp (SMB). **Capabilities:** the template drops all and adds back `NET_BIND_SERVICE` (the ports above), and `SETUID`, `SETGID`, `CHOWN` and `KILL` so the container can run its parts as their own users and stop them. That's less than Docker gives an ordinary container. Not privileged; `no-new-privileges` is set, and the root filesystem is read-only (the template mounts in-memory folders for the little that changes at run time). The proxy DHCP answers come from a small responder of this project's own (`wimguardium-proxydhcp`) on plain UDP sockets, so it needs no network-administration rights (`NET_ADMIN`, `NET_RAW`): dnsmasq's DHCP mode demands those, even for proxy DHCP, so dnsmasq only does TFTP here.

## Menu or zero-touch

| Variable | Default | Meaning |
|---|---|---|
| `AUTO_INSTALL` | `menu` | `menu`: the device shows the Windows Boot Manager menu with one entry, *Install Windows (erases this computer's disk)*, and waits (no countdown) for Enter. **Esc** leaves it, back to the firmware's boot menu. `auto`: the install starts at once |

> ⚠️ **`AUTO_INSTALL=auto` wipes the disk of any device that network-boots on that network**, with no keypress. Use it only on an isolated build network or VLAN.

## The install

- **Schneegans answer files** (they build and run `pe.cmd`) run as designed: WinPE runs the answer file's own `pe.cmd`, which finds `install.wim` on the share, partitions the disk, applies Windows, adds the drivers and the `$OEM$` payload, and restarts into the new Windows.
- **Other answer files** run through Windows Setup, which installs from the share. (A network-booted WinPE makes Setup look for a Windows Deployment Services server; the container clears the boot information it reads that from, once the share is connected, so Setup runs as it does from a USB stick. Setup carries the drivers WinPE loaded into the new Windows; not yet confirmed on Intel VMD hardware.)
- **No answer file:** Windows Setup runs interactively, installing from the share.

The answer file is `autounattend.xml` in the appdata `autoinstall/` folder, or generated from your [Schneegans link](#answer-file-from-a-schneegans-generator-link). It is served as a copy with the additions described below (the software stage's first-logon command, the firmware-installer block); your file is never changed. Your answer file usually holds a local admin password, so keep it in appdata and out of any repository.

### Answer file from a Schneegans generator link

If you build your `autounattend.xml` with Christoph Schneegans' [unattend generator](https://schneegans.de/windows/unattend-generator/), you don't have to copy the file over at all. Paste the generator link into `AUTOUNATTEND_URL`. That's the address the generator's *Bookmark selection* button gives you, and the link it writes into the file's first comment.

| Variable | Default | Meaning |
|---|---|---|
| `AUTOUNATTEND_URL` | *(empty)* | Your generator link. The container generates `/config/autoinstall/autounattend.xml` from it (replacing a hand-placed one). The link holds your local admin password, so it's never logged; mask it |
| `AUTOUNATTEND_AUTO_UPDATE` | `true` | `true`: regenerate at each update check. `false`: generate once, and again only when the link changes. **Highly recommended with `WINDOWS_ISO_AUTO_UPDATE=true`**, since a new Windows build may need the generator's newest fixes |

At each check the container downloads the generator's output for your link (one request, about 66 KB) and compares it with the current file. **It only replaces the file when the output actually differs**, so an unchanged result changes nothing that is served. If the site can't be reached or returns something that isn't an answer file, the current file stays. The generator is actively maintained and tracks new Windows releases, so regenerating picks up its fixes. The flip side: its changes reach your builds untested, the same as with the other auto-updates.

## Updates

The container is a thin **orchestrator**: the image holds scripts and standard Ubuntu packages, and no Windows media. Anything that changes with Windows releases (the ISO, Intel drivers, the answer file, the enrollment token) is fetched or renewed by the container itself, if you turn those options on. The image on `ghcr.io` changes rarely; update it the usual Unraid way (Docker tab "apply update", the Auto Update plugin, or Appdata Backup).

`AUTO_UPDATE_SCHEDULE` controls when the container checks for a newer Windows ISO, Intel drivers, answer file and enrollment token:

| Value | Behavior |
|---|---|
| *(empty, default)* | Check once at container start. Ideal if the container restarts nightly (e.g. Appdata Backup) |
| `0030` (an `HHMM` time) | Check at start **and** daily at that local time (here 12:30 AM). For containers that stay up for weeks |

Every check is a no-op when nothing is newer, so it's safe to run often.

## Optional: Windows 11 ISO builder (beta)

Keeps a current, **stock** Windows 11 install ISO in your `/iso` folder automatically, so you don't download it by hand. It's **off by default**; set `WINDOWS_ISO=true` to turn it on. Microsoft's catalog only ever serves the *current* release, so there's no release to pick: just on/off, whether to chase newer builds, and which edition to carry.

> **Beta, best-effort, no guarantees.** It relies on undocumented Microsoft catalog behavior and may break at any Windows release. It produces *unmodified* Microsoft media: it doesn't touch the image, and you are responsible for your own Windows licensing.

How it works: it asks Microsoft's own Windows Update catalog for the current Windows 11 ESD (consumer, or business for Enterprise), downloads it, verifies its SHA-256, and reconstructs a bootable ISO entirely in userspace (`wimlib-imagex` + `genisoimage`), keeping the media's own Microsoft-signed boot files. The result is always `/iso/Windows11.iso`, replaced in place.

| Variable | Default | Meaning |
|---|---|---|
| `WINDOWS_ISO` | `false` | `true` builds `/iso/Windows11.iso` (the current release) |
| `WINDOWS_ISO_AUTO_UPDATE` | `true` | When `WINDOWS_ISO=true`: `true` rebuilds it as Microsoft ships newer builds; `false` keeps the one first built |
| `WINDOWS_ISO_LANG` | `en-us` | Media language |
| `WINDOWS_ISO_EDITION` | `Pro` | The one edition the ISO carries: `Pro`, `Home`, `Education`, `Pro Education`, `Pro for Workstations`, `Enterprise`, an N variant (e.g. `Pro N`), or `Home Single Language`. `all` keeps every consumer edition. Changing it rebuilds the ISO |

**Edition:** the ISO carries just the edition you pick (smaller ISO, faster network installs). Pick the one your answer file installs: an answer file that selects "Windows 11 Pro" fails on a Home-only ISO. `Enterprise` editions come from Microsoft's business (volume) ESD, all others from the consumer ESD; the edition image itself is exported unmodified.

Notes:
- `/iso` must be mapped **read-write** for this, and writable by user 99 (Unraid's `isos` share normally is).
- The first build downloads a multi-GB ESD and takes a while; it runs in the background, and the container starts serving as soon as the ISO exists.
- The ISO is UDF + ISO 9660, like Microsoft's own media, so `sources/install.wim` stays one file even past 4 GiB. After packaging, the builder reads `install.wim` back out of the ISO and checks its hash.

## Optional: drivers for WinPE and custom files (beta)

On modern Intel machines, WinPE often can't see the NVMe disk until the **Intel RST/VMD storage driver** is loaded. With `RST_DRIVERS=true` the container **pulls the current Intel RST/VMD drivers straight from Intel's download CDN**, extracts them in userspace, and loads them into WinPE. Off by default.

> **Beta, best-effort, no guarantees.** It relies on Intel's undocumented download-redirect behavior and the internal packing of `SetupRST.exe`; either can change at any Intel release. It stages *unmodified* Intel driver files.

How it works: for each Intel generation it covers, it resolves that generation's *current* driver via Intel's `cdrdv2` content redirect, downloads `SetupRST.exe`, and extracts the `.inf/.sys/.cat` (via `7z`, twice: the driver is a zip embedded in the installer). Drivers go under `$WinPEDriver$\`, which the container puts into WinPE; Schneegans' `pe.cmd` also adds them to the new Windows.

**Custom content** goes in the appdata folder `injection/custom/`:
- `$WinPEDriver$\<name>\`: extra drivers for WinPE, e.g. a USB or dock network adapter (see below).
- Anything else, e.g. `$OEM$\$$\Setup\Scripts\enroll.ppkg` (or let the [enrollment package option](#optional-entra-enrollment-package-beta) manage that one), is served from the install share for `pe.cmd` to copy into the new Windows.

Custom content is used even when `RST_DRIVERS=false`.

| Variable | Default | Meaning |
|---|---|---|
| `RST_DRIVERS` | `false` | `true` pulls the current Intel RST/VMD storage drivers (every Intel client generation in the table below, each tracking its latest version) |
| `RST_DRIVERS_AUTO_UPDATE` | `true` | When `RST_DRIVERS=true`: `true` re-pulls newer Intel drivers when available; `false` keeps those first pulled |

| Intel page id | Covers | Driver |
|---|---|---|
| `19755` | 8th / 9th Gen | `iaStorAC` + `iaAHCIC` (SATA RAID / AHCI) |
| `19512` | 10th / 11th Gen | `iaStorAC` + `iaAHCIC` |
| `849936` | 12th–15th Gen + Core Ultra Series 1/2 | `iaStorVD` (VMD) |
| `920456` | Core Ultra Series 3 | `iaStorVD21` (VMD) |

WinPE loads every staged driver but only the one matching the booting machine binds, so stacking all generations is safe. VMD exists only on 11th-Gen-and-newer; the 8th–11th-Gen packages are the older SATA-RAID driver, relevant only if that firmware is in RAID mode. If Intel changes `SetupRST.exe`'s packing, the build fails safe: it logs and keeps the last good set.

### USB / dock network adapters

WinPE needs the network to reach the install share. Most onboard and common USB adapters work with WinPE's own drivers, but many USB-C docks and USB Ethernet adapters (e.g. ASIX AX88179, some Realtek variants) have none, and WinPE stops at *"Could not reach the install share"*. To fix it, add that adapter's driver:

1. On a Windows machine with the dock or adapter attached, find the chip: *Device Manager → the adapter → Properties → Details → Hardware Ids* (e.g. `USB\VID_0B95&PID_1790`), or run `Get-PnpDevice -Class Net | Format-List FriendlyName,HardwareID`.
2. Get the vendor's **Windows 10/11 x64** driver (the `.inf`, `.sys` and `.cat` files, not a setup `.exe`; extract the installer with 7-Zip if that's all there is). On a machine where the adapter already works, `pnputil /export-driver` exports the installed one.
3. Put the files in their own subfolder: `injection/custom/$WinPEDriver$/<name>/` (e.g. `$WinPEDriver$/ASIX-AX88179/`). The container picks them up for the next boot.

These drivers are site-specific, so the image never ships any: add only the ones your docks need. **Not every dock can network-boot:** that depends on the laptop firmware supporting the dock's chip. If no network-boot entry appears, try a different dock or adapter.

## Optional: Entra enrollment package (beta)

Set `PROVISIONING_PACKAGE=true` and the container keeps a current **`enroll.ppkg`** at `$OEM$\$$\Setup\Scripts\enroll.ppkg` in the install payload. That's a Windows provisioning package carrying a **bulk enrollment token**: applied on a new device (for example by your answer file's first-logon script), it joins the device to Microsoft Entra ID and, through MDM auto-enrollment, to Intune. Nobody has to run Windows Configuration Designer, and the token never lapses, because the container renews it.

| Variable | Default | Meaning |
|---|---|---|
| `PROVISIONING_PACKAGE` | `false` | `true` keeps a current bulk-enrollment `enroll.ppkg` in the install payload |

> **Beta, best-effort, no guarantees.** The token request uses the same **undocumented** Entra endpoint Windows Configuration Designer uses. Microsoft can change it at any time. When a renewal fails, the container keeps the current package (it stays valid until its own expiry) and says so in the log.

**One-time setup.**

1. **In your tenant**, create a dedicated **Device Enrollment Manager** account. Give it the **Cloud Device Administrator** role (Entra requires that role to create bulk tokens) and *no* tenant-wide admin role. Make sure it can sign in without MFA, and that accounts named `package_*` can too, because every built device joins as one of them. The usual setup: exclude the Cloud Device Administrator role, plus a dynamic group with the rule `user.userPrincipalName -startsWith "package_"`, from your MFA Conditional Access policies. *Users may join devices to Microsoft Entra* must include the `package_*` accounts (simplest: **All**), and the Intune MDM user scope must cover them too.
2. **Start the container with `PROVISIONING_PACKAGE=true`** and watch its log. It prints a code: open `https://microsoft.com/devicelogin`, enter the code, and sign in as the enrollment account, ideally in a private browser window. **Global Administrator sign-ins are refused**, and so is any account without Cloud Device Administrator. Missed the 15-minute window? A new code appears about every 16 minutes until someone signs in.

**After that it's automatic.** At every update check, the container:

- renews its stored sign-in. Entra hands back a new one each time, so it never goes stale as long as the container checks at least once every 90 days.
- requests a new **90-day** bulk token when the current one has 30 days or less left (Entra rejects lifetimes near the old 180-day maximum) and builds `enroll.ppkg` from it.

You only sign in again if the stored sign-in is revoked: the account's password is reset, its sessions are revoked, it's disabled, a policy starts forcing periodic sign-in, or the container is off for more than 90 days. The log then shows a new code, and the current package keeps working meanwhile.

**Good to know.**

- **Each renewal creates a new `package_<id>@yourdomain` account** in Entra (about four a year), and devices joined with that package are registered to it. The enrollment account can't delete users, so tidy up old `package_*` accounts by hand once no build still uses them. They're harmless if left.
- **Secrets on disk:** the stored sign-in lives in `/config/provisioning/` (mode 700) and is included in your appdata backups. It can only create bulk tokens and join devices, not administer the tenant, which is why Global Admins are refused. The package itself carries the bulk token, so any device that can network-boot from the container can read it (see [Security](#security)).
- **How the package is built:** a `.ppkg` is a WIM. The container fills a byte-exact copy of what Windows Configuration Designer writes for *Accounts → Azure (Authority + BPRT)* and packs it with `wimlib`. Nothing else is in the package: no device name, accounts or OOBE settings.
- If you'd rather place your own `enroll.ppkg` under `injection/custom/`, leave this off. With it on, the managed package replaces a hand-placed one (the log notes it).

## Software at first logon

A freshly installed Windows reaches the sign-in screen with only its inbox drivers and none of the runtimes or software your apps need. The first-logon software stage closes that gap during the build, in this order: **drivers**, then **runtimes**, then **your software**. Everything is installed for all users. All settings are off and the software list is empty by default, so a stock container changes nothing.

### Drivers

Audio, cameras (and so Windows Hello), graphics, and sometimes touchpad or newer Wi-Fi otherwise arrive later, once Windows Update or your management tools catch up.

| Variable | Default | Meaning |
|---|---|---|
| `WINDOWS_UPDATE_DRIVERS` | `false` | `true`: install every driver Windows Update offers for the device (any brand). This is the baseline the tools below build on |
| `OEM_DRIVERS` | `false` | `business` (or `true`): the manufacturer's **business update tool** where the model supports it, run unattended for drivers, BIOS and firmware. Where none applies, the model's **OEM driver pack** if one exists. `all`: as `business`, plus the manufacturer's **consumer tool** on models no business tool supports |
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

Downloads outside winget and the Store are checked for a valid signature from the expected publisher before they run. The full list, with every package ID and match rule, is [`wimguardium-software.json`](shared/software/wimguardium-software.json); pull requests for more vendors are welcome.

### Runtimes

The foundation most software expects, so its installers don't stop to fetch prerequisites or fail without them.

| Variable | Default | Meaning |
|---|---|---|
| `RUNTIMES` | `false` | `supported`: runtimes their makers still support. `all` (or `true`): also the out-of-support ones older software may need |

| | `supported` | added by `all` |
|---|---|---|
| Visual C++ | 2015 and later (x64, x86; ARM64 on ARM devices) | 2005, 2008, 2010, 2012, 2013 (x64, x86) |
| .NET | every release Microsoft still supports (today 10 and 11): Desktop Runtime x64 and x86, ASP.NET Core Runtime | every retired release back to 3.1 |
| .NET Framework | 3.5 (includes 2.0 and 3.0; 4.8.1 is built into Windows 11) | |
| Java | Eclipse Temurin JRE for every LTS release Adoptium ships (today 8, 11, 17, 21, 25) | |
| Other | Visual Studio Tools for Office runtime | DirectX 9 End-User Runtime (June 2010) |

- **Never stale.** The .NET releases come from Microsoft's own release catalog and the Java releases from Adoptium's, both read at build time. So a new .NET or Java LTS is picked up, and a retired .NET moves from `supported` to `all`, without a container update.
- **Sources.** winget first. The fallbacks are Microsoft's version-agnostic links (Visual C++), Microsoft's .NET catalog links (SHA-512 checked; also the only source for the x86 Desktop Runtime) and Adoptium's latest-installer link (Java). .NET Framework 3.5 is a Windows feature whose files come from Windows Update.
- **Java on the PATH.** Each Temurin JRE installs side by side; the log shows which `java` the PATH finds.
- **Out of support means unpatched.** `all` installs runtimes that get no more security fixes. Use it when your software needs them, and patch what you install either way (NinjaOne, Intune or similar). The JREs and .NET also need ongoing updates.

### Your software

The appdata folder's `software/` subfolder (`/config/software`) is where you add anything the stage doesn't cover. On first start the container creates `software.txt` there with commented examples. It installs nothing until you uncomment or add a line:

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
- **Silent switches.** MSI installs silently by itself. For an EXE, the switches are detected from the installer technology: WiX Burn, Inno Setup, NSIS, InstallShield and Advanced Installer. Give them after `|` for anything else; unrecognised EXEs are skipped with a note in the log. Squirrel installers install for one user only, so they're skipped.
- **Safety.** Every installer gets 30 minutes. One that waits on a hidden prompt is stopped so the build carries on. Downloads must carry a valid digital signature. Files you drop in the folder install even if unsigned, with a warning in the log.
- **Prefer winget and links over files.** They fetch the current version at build time, while a dropped file is frozen at whatever you put there. The folder is served from the install share, so large installers are fine.
- **Microsoft 365 Apps / Office.** Build a configuration with Microsoft's [Office Customization Tool](https://config.office.com/deploymentsettings), export it, and put the `.xml` in the folder. Any file name works, and so does a file written by hand or by another tool: a file whose root element is `<Configuration>` is treated as an Office configuration. It installs with the dropped files (name order), or name it in the list as `office:<file>.xml` to choose when. At first logon the stage downloads the Office Deployment Tool's `setup.exe` from Microsoft's Office CDN (`officecdn.microsoft.com`, always the current version), checks that Microsoft signed it, and runs `setup.exe /configure` with your file, unchanged; Office itself downloads from Microsoft (2–3 GB) unless your file names a `SourcePath`. Up to 2 hours. The Office Deployment Tool itself judges the file: when it fails, the build log shows its exit code and its own logs are kept in `C:\ProgramData\Build\Office`. To check a file before a build, import it in the customization tool. The container log also describes each configuration file and warns when it would show Office setup's window (set the installation display to **Off**), doesn't accept the license terms for users, or installs from a path devices must reach. Deploy Office from one place: if Intune or your RMM also deploys Microsoft 365 Apps, pick one.
- **Ninite** isn't supported directly. The free version is licensed for home use only and waits for a click when it finishes. A Ninite Pro installer works as a dropped file with `| /silent .`, and nearly everything Ninite offers is also on winget.

### How the stage works

- **Where it runs.** The container serves `wimguardium-software.ps1`, its catalog and your software folder with the install (they land in `C:\Windows\Setup\Scripts` and `C:\Windows\Setup\Software`). It also inserts a call to the script as the **first** of the served answer file's FirstLogon commands. So it finishes before your own first-logon steps, such as enrollment and the final restart. Your file is never changed.
- **Requirements.** An answer file with FirstLogon commands. Schneegans files have them, and with auto-logon they run unattended.
- **Never fails a build, never restarts mid-way.** Every step logs and moves on. Updates that need a restart (BIOS, firmware) finish at the build's own final restart. Without internet only the installers in your software folder run.
- **Time.** Installing the OSD module takes about 3 minutes, and the Windows Update sweep about 5–20. Vendor tools add roughly 10–30 more, including BIOS. `RUNTIMES=all` adds about 50 installs and, in testing, about 1 h 40 min (the DirectX web setup alone about 25 min, .NET Framework 3.5 about 15); `supported` is much shorter.
- **Always the latest.** Everything is downloaded on the device at build time, so a change in any of it reaches your builds untested, as with the other auto-updates.

**Tested so far** (in a VM, every setting on): the firmware install block, Windows Update, the unknown-make path, a winget install for all users (Intel Driver & Support Assistant) and a Store app provisioned for all users (Samsung Update), every runtime in `RUNTIMES=all` (Visual C++ 2005 to 2015+, .NET Framework 3.5, VSTO, DirectX, .NET 3.1 to 11 including 32-bit and ASP.NET Core, Java 8 to 25), and each kind of software-list entry (winget, Store, a signed MSI link, a dropped NSIS EXE, an Office configuration file). The Dell, HP and Lenovo paths, the other consumer and chip tools, and the vendor-page download (AMD) still need real hardware; this section will say so as each one is confirmed.

Log: `C:\ProgramData\Build\Software.log` on the built device (Dell Command Update also writes `DellCommandUpdate.log` there, and each MSI a `msi-<name>.log`). Progress also shows in the console window during the auto-logon.

## Block software installs from firmware

Many motherboards and some laptops carry a program in their firmware that Windows runs at every boot: the *Windows Platform Binary Table* (WPBT). Vendors use it to install their utilities on a clean install, for example ASUS Armoury Crate, plus MSI and Gigabyte tools.

| Variable | Default | Meaning |
|---|---|---|
| `BLOCK_FIRMWARE_INSTALLERS` | `false` | `true`: Windows ignores the firmware's program, so only what you (or the software stage) install arrives |

- **How.** The served answer file's `pe.cmd` gets two more lines before its final reboot. They set Windows' own switch for this, `DisableWpbtExecution`, in the new installation's registry. It's written offline, so it's in place before Windows first boots.
- **Requirements.** An answer file that installs through `pe.cmd` (Schneegans generator).
- **Side effect.** The same mechanism carries the persistence agent of anti-theft products such as **Absolute (Computrace)**. With this on, Windows won't run it, so leave it off on fleets that rely on Absolute.

## Security

- The share is **read-only**, for one user (`pxe`) with a random password generated on first start (`/config/.smb-password`). WinPE carries that password, so **any device that can network-boot from the container can read the share**: the answer file (with your local admin password) and the enrollment package. That's the same exposure as any network install server. Keep the container on a build network, and remember the enrollment token's 90-day life.
- The share answers only the container's own subnet (the one proxy DHCP reaches), speaks SMB 3 only and requires signing; no guest or anonymous access.
- Nothing is served beyond the install: no web UI, no other shares.
- **Least privilege inside the container.** Only a small supervisor and Samba (which switches to the share's user per connection) run as root. Everything that downloads, unpacks or writes `/config` runs as `nobody:users` (99:100, Unraid's usual owner for appdata), and so does the log watcher. The proxy DHCP responder and dnsmasq bind their ports and then run as `nobody`. On first start the container gives existing `/config` files to 99:100.

## Volumes

| Container path | Contents |
|---|---|
| `/config/autoinstall` | Your answer file (`autounattend.xml`) |
| `/config/injection` | The driver and custom-file build; `custom/` holds your own WinPE drivers and `$OEM$` files |
| `/config/software` | Your software: `software.txt` and installer files for the first-logon stage |
| `/config/provisioning` | Enrollment-package state (secret) |
| `/config/boot-fallback` | Devices given the fallback boot manager automatically |
| `/config/serve` | What is served (rebuilt as needed): `tftp/`, the `share/`, and the service settings |
| `/iso` | The Windows ISO |

## Troubleshooting

- **The device doesn't network-boot.** Is the container on the same network segment? With `PXE_LOG=full` the log shows every proxy DHCP answer and TFTP transfer; no `[proxydhcp]` line at all means the device's broadcasts don't reach the container. Only 64-bit UEFI devices are answered; others are logged once (*not a 64-bit UEFI device (legacy BIOS)*).
- **"Access Denied" or the device skips network boot:** see [Boot managers and Secure Boot certificates](#boot-managers-and-secure-boot-certificates).
- **"Could not reach the install share"** in WinPE: WinPE has no driver for the network adapter (common with USB and dock adapters). See [USB / dock network adapters](#usb--dock-network-adapters).
- **The install itself:** `X:\Windows\Panther` in WinPE; on the built device, `C:\Windows\Panther\setupact.log` and the logs in `C:\ProgramData\Build`.

## Building it yourself

The image carries no Windows media and no version pins, so there are no build args. From the repository root:

```
docker build -f wimguardium/Dockerfile -t wimguardium .
```

| Folder | What's in it |
|---|---|
| `wimguardium/` | The image: its Dockerfile, the start-up script (`wimguardium-entrypoint`), the serving setup (`wimguardium-stage`), the proxy DHCP responder (`wimguardium-proxydhcp`) and the network-boot log reader (`wimguardium-watch`). |
| `shared/` | The builders: Windows ISO (`winiso-build`), drivers and custom files (`winject-build`), enrollment package (`ppkg-build`), the served answer-file copy (`answerfile-build`), and `software/` (the first-logon software stage). |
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
