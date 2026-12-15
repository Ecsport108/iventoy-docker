# iventoy-docker

An unofficial container for [iVentoy](https://www.iventoy.com), the PXE server that network-boots ISO files.
It's built and tested for **Unraid**. It should run on any Linux Docker host, but YMMV elsewhere.

**Not affiliated with iVentoy or its author.** iVentoy is closed-source software © longpanda.

> I built this for my own use and I'm sharing it publicly in case it's useful to you. I'll maintain and support it as much as I reasonably can, but it comes with no guarantees — **use at your own discretion.**

> **Only installing Windows?** [winpxe](winpxe/README.md), in this repository, does network installs of Windows without iVentoy: Microsoft's own signed boot files with Secure Boot on, no key enrollment on devices, no license restrictions, and the same optional builders.

## Why this image

| | This image | Typical iVentoy images |
|---|---|---|
| Privileged mode | **No** | Required |
| Capabilities | **All dropped**, except `NET_BIND_SERVICE` with host networking (none at all with a dedicated IP) | All |
| `no-new-privileges` | Yes | No |
| iVentoy binaries in the image | **None.** The official archive is downloaded at start and its SHA-256 verified | Bundled |
| Updates | The container keeps the newest iVentoy (and, optionally, a current Windows ISO, Intel drivers and Entra enrollment package) pulled, verified or renewed automatically | Manual, or stalled |

### How it avoids privileged mode

At startup iVentoy mounts a private, writable copy of `/sys` to read the host's hardware UUID, and that's the only reason it needs `CAP_SYS_ADMIN`.
A ~40-line preload library ([`iventoy/nosysmount.c`](iventoy/nosysmount.c)) answers that one `mkdir/mount/umount/rmdir` sequence by pointing iVentoy at the container's normal, **read-only** `/sys`.
Nothing else is changed: iVentoy's files are untouched and its hardware fingerprint is identical to a privileged run.
No other capability is needed: DHCP, proxy DHCP, TFTP, HTTP, NBD, iSCSI, SMB and NFS all work without `NET_ADMIN` or `NET_RAW`.

### Licensing: read this

- **iVentoy Free is for personal, non-commercial use only** (EULA §3.10), apart from evaluating Pro before you buy it. Business use needs [iVentoy Pro](https://www.iventoy.com/en/doc_edition.html), licensed to the business.
- iVentoy's EULA allows redistributing Free only as the original, unaltered archive. That's why this image doesn't contain iVentoy: it downloads the official archive from [ventoy/PXE releases](https://github.com/ventoy/PXE/releases) and verifies the published SHA-256.
- The files in this repository (Dockerfile, scripts, preload library, template) are MIT-licensed.

## Install on Unraid

1. Docker tab → **Add Container** → Template URL:
   `https://raw.githubusercontent.com/Ecsport108/iventoy-docker/main/unraid/iventoy.xml`
2. Check the two paths:
   - **Appdata** `/mnt/user/appdata/iventoy` holds settings, scripts, logs and the download cache.
   - **ISO folder** `/mnt/user/isos/iVentoy`. Use a folder just for iVentoy: every ISO in it appears on the boot menu. Read-only is fine, unless you enable the [Windows ISO builder](#optional-windows-11-iso-builder-beta), which writes to it.
3. Apply, open the web UI (port 26000) and:
   - choose the **DHCP server mode** in Configuration. On a network that already has a DHCP server you can't change, use **ProxyNet**: iVentoy then only answers PXE clients and never hands out IP addresses.
   - start the PXE service once from the main page. With **Auto-start PXE** = true, it starts on its own after that.
4. Recommended: turn on iVentoy's web UI login (1.0.51+), and leave the boot menu timeout at 0, so nothing installs unless someone picks it.
5. Network-boot machines once, from the firmware's one-time boot menu (F12 or similar), and keep the disk first in the boot order. The install forces only its first restart to the disk; Windows Setup restarts again later, and a machine set to boot from the network first lands back at the iVentoy menu there.

The first start needs internet access to download iVentoy (about 28 MB). After that the archive is cached in `appdata/iventoy/cache`.

### Networking

**Host networking (default).** PXE relies on broadcasts, which don't cross Docker's bridge network. With host networking, iVentoy uses the server's IP. Ports used: 67, 69 and 4011/udp; 26000, 16000, 16001 (HTTPS boot), 10809, 3260, 10445 and 12049/tcp. Make sure nothing else on the host uses them.

**Dedicated IP (`br0`/custom network).** Set Network Type to your custom network, give it a **fixed IP outside your DHCP server's pool**, and in Extra Parameters replace `--cap-add=NET_BIND_SERVICE` with:
```
--cap-drop=ALL --security-opt=no-new-privileges --sysctl net.ipv4.ip_unprivileged_port_start=0
```
The container then runs with **no capabilities at all**. iVentoy must be on the same LAN/VLAN as the clients (Proxy/ProxyNet modes) unless your DHCP server is set up for External/ExternalNet mode.

## Versions and updates

This image is a thin **orchestrator**: it contains no iVentoy. At start it resolves the newest iVentoy release, downloads the official archive and verifies its **SHA-256** before running it unmodified.

| `IVENTOY_VERSION` | Behavior |
|---|---|
| *(empty, recommended)* | Run the **newest** iVentoy release, re-checked on every update pass |
| `1.0.52` | Pin that exact version (hold back or roll back; not auto-updated) |

Updates (iVentoy, and the optional Windows ISO / Intel drivers below) are pulled by the container itself on the schedule you set — see `AUTO_UPDATE_SCHEDULE`. A newer iVentoy is swapped in place, hash-verified, with a brief PXE restart. The container image on `ghcr.io` only carries the wrapper (entrypoint + builders), so you update it rarely, the usual Unraid way (Docker tab "apply update", the Auto Update plugin, or Appdata Backup).

**iVentoy's in-app updater is disabled.** It can't work in a container: it stops iVentoy to swap files, which stops the container (and Unraid doesn't restart it on its own), anything it installed would be replaced at the next start anyway, and the uploaded package isn't hash-checked. So the container blocks it without modifying iVentoy: an update attempt from the web UI fails at the upload step, before anything is stopped, and iVentoy keeps running. The container keeps itself current instead (see `AUTO_UPDATE_SCHEDULE`).

Settings (`config.dat`), a Pro license file, `user/` and logs are kept across updates. iVentoy's own release files are replaced each time, the same as its own updater does.

### Auto-update schedule

`AUTO_UPDATE_SCHEDULE` controls when the container checks for — and pulls — a newer iVentoy, Windows ISO and Intel drivers:

| Value | Behavior |
|---|---|
| *(empty, default)* | Check once at container start. Ideal if the container restarts nightly (e.g. Appdata Backup) |
| `0030` (an `HHMM` time) | Check at start **and** daily at that local time (here 12:30 AM). For containers that stay up for weeks |

Every check is a no-op when nothing is newer, so it's safe to run often.

## Optional: Windows 11 ISO builder (beta)

A convenience feature that keeps a current, **stock** Windows 11 install ISO in your `/iso` folder automatically, so you don't download it by hand. It's **off by default**; set `WINDOWS_ISO=true` to turn it on. Microsoft's catalog only ever serves the *current* release, so there's no release to pick — just on/off, whether to chase newer builds, and which edition to carry.

> **Beta, best-effort, no guarantees.** It relies on undocumented Microsoft catalog behavior and may break at any Windows release. It produces *unmodified* Microsoft media — it doesn't touch the image, and you are responsible for your own Windows licensing.

How it works: it asks Microsoft's own Windows Update catalog for the current Windows 11 ESD (consumer, or business for Enterprise), downloads it, verifies its SHA-256, and reconstructs a bootable ISO entirely in userspace (`wimlib-imagex` + `genisoimage`) — keeping the media's own Microsoft-signed UEFI/BIOS boot files, so Secure Boot is unaffected. The result is always `/iso/Windows11.iso`, replaced in place (so iVentoy never needs re-binding).

| Variable | Default | Meaning |
|---|---|---|
| `WINDOWS_ISO` | `false` | `true` builds `/iso/Windows11.iso` (the current release) |
| `WINDOWS_ISO_AUTO_UPDATE` | `true` | When `WINDOWS_ISO=true`: `true` rebuilds it as Microsoft ships newer builds; `false` keeps the one first built. Only applies when the builder is on |
| `WINDOWS_ISO_LANG` | `en-us` | Media language |
| `WINDOWS_ISO_EDITION` | `Pro` | The one edition the ISO carries: `Pro`, `Home`, `Education`, `Pro Education`, `Pro for Workstations`, `Enterprise`, an N variant (e.g. `Pro N`), or `Home Single Language`. `all` keeps every consumer edition. Changing it rebuilds the ISO |

**Edition:** the ISO carries just the edition you pick (smaller ISO, faster network installs). Pick the one your answer file installs: an answer file that selects "Windows 11 Pro" fails on a Home-only ISO. `Enterprise` editions come from Microsoft's business (volume) ESD, all others from the consumer ESD; the edition image itself is exported unmodified.

Checks run on each auto-update pass — see `AUTO_UPDATE_SCHEDULE` above. A rebuild happens only when a newer build exists (and only if `WINDOWS_ISO_AUTO_UPDATE=true`).

Notes:
- `/iso` must be mapped **read-write** for this.
- The first build downloads a multi-GB ESD and takes a while; it runs in the background, so iVentoy starts and serves immediately.
- The ISO is UDF + ISO 9660, like Microsoft's own media, so `sources/install.wim` stays one file even past 4 GiB. (Earlier versions split it into `install.swm` parts; iVentoy then saw only a generic WinPE disc, which failed to boot with `winload.efi` error `0xc00000bb`.) After packaging, the builder reads `install.wim` back out of the ISO and checks its hash.

## Optional: Windows driver-injection builder (beta)

For unattended Windows installs on modern Intel machines, WinPE often can't see the NVMe disk until the **Intel RST/VMD storage driver** is loaded. iVentoy's *injection* feature solves this by extracting an archive into WinPE (`X:\`) at boot. This builder assembles that archive for you: it **pulls the current Intel RST/VMD driver straight from Intel's download CDN**, extracts it in userspace, and merges it with any custom files you provide into one `/config/injection/injection.zip`. Off by default; set `RST_DRIVERS=true`.

> **Beta, best-effort, no guarantees.** It relies on Intel's undocumented download-redirect behavior and the internal packing of `SetupRST.exe`; either can change at any Intel release. It stages *unmodified* Intel driver files.

How it works: for each Intel generation it covers, it resolves that generation's *current* driver via Intel's `cdrdv2` content redirect, downloads `SetupRST.exe`, and extracts the `.inf/.sys/.cat` (via `7z`, twice — the driver is a zip embedded in the installer's PE). It stages those under `$WinPEDriver$\` (Windows Setup loads anything there) and copies your custom content in at the archive root. The archive is replaced in place, so iVentoy needs no re-binding.

**Custom content** goes in the appdata folder `injection/custom/` (i.e. `/config/injection/custom/` in the container). Anything there is merged into the archive — e.g. extra drivers (see [USB / dock network adapters](#usb--dock-network-adapters)), or your own `enroll.ppkg` under `$OEM$\$$\Setup\Scripts` (or let the [enrollment package option](#optional-entra-enrollment-package-beta) manage that one). **If that folder has files, the archive is built even when `RST_DRIVERS=false`** (a custom-only archive); with `RST_DRIVERS=true` the drivers are added too.

| Variable | Default | Meaning |
|---|---|---|
| `RST_DRIVERS` | `false` | `true` pulls the current Intel RST/VMD storage drivers and builds the injection archive with them (every Intel client generation — see the table below — each auto-tracking its latest version) |
| `RST_DRIVERS_AUTO_UPDATE` | `true` | When `RST_DRIVERS=true`: `true` re-pulls newer Intel drivers when available; `false` keeps those first pulled. Only applies when drivers are on |

Driver coverage when `RST_DRIVERS=true` (one Intel download page per generation; each auto-tracks its current version):

| Page id | Covers | Driver |
|---|---|---|
| `19755` | 8th / 9th Gen | `iaStorAC` + `iaAHCIC` (SATA RAID / AHCI) |
| `19512` | 10th / 11th Gen | `iaStorAC` + `iaAHCIC` |
| `849936` | 12th–15th Gen + Core Ultra Series 1/2 | `iaStorVD` (VMD) |
| `920456` | Core Ultra Series 3 | `iaStorVD21` (VMD) |

WinPE loads every staged driver but only the one matching the booting machine binds, so stacking all generations is safe. VMD exists only on 11th-Gen-and-newer; the 8th–11th-Gen packages are the older SATA-RAID driver, relevant only if that firmware is in RAID mode. (These generations are built in via `winject-build --pages`; the container always pulls the full set when drivers are enabled, so no per-model configuration is needed.)

Notes:
- The archive layout produced is `$WinPEDriver$\rst-<id>\…` (drivers) plus everything from `injection/custom/`. That matches the WinPE/`$OEM$` conventions Windows Setup expects.
- **You still bind the archive once** per Windows ISO in iVentoy's *Image Management* page. Because the filename is stable and replaced in place, iVentoy picks up new builds with no re-binding.
- If Intel changes `SetupRST.exe`'s packing, the build fails safe — it logs and keeps the last-good archive.
- Whenever the archive has a network driver under `$WinPEDriver$\`, the builder also adds `Windows\System32\ventoy\pnp_drv_load.bat`, which loads it early (see the next section). If you put your own file at that path in `injection/custom/`, yours is used instead.

### USB / dock network adapters

iVentoy's WinPE helper brings up the network and attaches the ISO **before** Windows Setup starts, using only WinPE's built-in drivers. Most onboard and common USB NICs work. Many USB-C docks and USB Ethernet adapters (e.g. ASIX AX88179, some Realtek variants) have no inbox driver, so the boot stalls: Setup can't find `install.wim`, and `X:\Windows\System32\ventoy\vtoype.log` shows `NIC NOT found`.

To fix it, add that adapter's driver as custom content:

1. On a Windows machine with the dock or adapter attached, find the chip: *Device Manager → the adapter → Properties → Details → Hardware Ids* (e.g. `USB\VID_0B95&PID_1790`), or run `Get-PnpDevice -Class Net | Format-List FriendlyName,HardwareID`.
2. Get the vendor's **Windows 10/11 x64** driver (the `.inf`, `.sys` and `.cat` files, not a setup `.exe`; extract the installer with 7-Zip if that's all there is).
3. Put the files in their own subfolder: `injection/custom/$WinPEDriver$/<name>/` (e.g. `$WinPEDriver$/ASIX-AX88179/`). The container rebuilds the archive, and the loader is added automatically.

These drivers are site-specific, so the image never ships any: add only the ones your docks need.

**Which driver is used:**
- **Adapter supported natively by WinPE:** WinPE's own driver is used, and nothing needs staging.
- **Adapter not supported:** your staged driver is loaded, provided it's under `$WinPEDriver$` as above *and* no other network adapter in the machine is natively supported.

That second condition comes from how the hook works. Just before it waits for a network adapter, iVentoy's helper runs `X:\Windows\System32\ventoy\pnp_drv_load.bat`. iVentoy writes that file itself, to load WinPE's built-in drivers, whenever *any* adapter in the machine has one, even an adapter that isn't the one you're booting from. Its file then replaces the one this image pre-places, which loads the network-class `.inf` files from `X:\$WinPEDriver$`. Our loader therefore runs only when iVentoy has nothing of its own to load. Example: a laptop whose built-in Ethernet WinPE supports, booted through a USB dock with an unsupported chip, won't bring up the dock; plug the cable into the built-in port instead. (Seen in iVentoy 1.0.52. The hook is undocumented, so a future iVentoy release could change or drop it.)

If a dock NIC doesn't come up, read `vtoype.log` (in WinPE, or in the appdata `log/client/<client-ip>.zip` that iVentoy uploads after each boot).

Related firmware notes from real hardware:
- **Secure Boot "Standard" mode** boots through a Microsoft-signed shim, which needs the firmware option *Allow Microsoft 3rd Party UEFI CA* (Lenovo and others ship with it off). Without it you get *"EFI PXE … boot failed"*. Secure Boot itself stays on.
- **Not every dock can PXE boot.** Network boot from a USB NIC depends on the laptop firmware supporting that chip. If no PXE entry appears, try a different dock or adapter.
- **Garbled or "stitched" screen in WinPE:** set iVentoy's boot resolution (*Configuration*) to a standard mode such as `1920x1080`. The screen can stay black while WinPE loads and then appear normally.

## Optional: Entra enrollment package (beta)

Set `PROVISIONING_PACKAGE=true` and the container keeps a current **`enroll.ppkg`** in the injection archive at `$OEM$\$$\Setup\Scripts\enroll.ppkg`. That's a Windows provisioning package carrying a **bulk enrollment token**: applied on a new device (for example by your answer file's first-logon script), it joins the device to Microsoft Entra ID and, through MDM auto-enrollment, to Intune. Nobody has to run Windows Configuration Designer, and the token never lapses, because the container renews it.

| Variable | Default | Meaning |
|---|---|---|
| `PROVISIONING_PACKAGE` | `false` | `true` keeps a current bulk-enrollment `enroll.ppkg` in the injection archive (builds the archive even when `RST_DRIVERS=false`) |

> **Beta, best-effort, no guarantees.** The token request uses the same **undocumented** Entra endpoint Windows Configuration Designer uses. Microsoft can change it at any time. When a renewal fails, the container keeps the current package (it stays valid until its own expiry) and says so in the log.

**One-time setup.**

1. **In your tenant**, create a dedicated **Device Enrollment Manager** account. Give it the **Cloud Device Administrator** role (Entra requires that role to create bulk tokens) and *no* tenant-wide admin role. Make sure it can sign in without MFA, and that accounts named `package_*` can too, because every built device joins as one of them. The usual setup: exclude the Cloud Device Administrator role, plus a dynamic group with the rule `user.userPrincipalName -startsWith "package_"`, from your MFA Conditional Access policies. *Users may join devices to Microsoft Entra* must include the `package_*` accounts (simplest: **All**), and the Intune MDM user scope must cover them too.
2. **Start the container with `PROVISIONING_PACKAGE=true`** and watch its log. It prints a code: open `https://microsoft.com/devicelogin`, enter the code, and sign in as the enrollment account, ideally in a private browser window. **Global Administrator sign-ins are refused**, and so is any account without Cloud Device Administrator. Missed the 15-minute window? A new code appears about every 16 minutes until someone signs in.

**After that it's automatic.** At every update check (container start, plus the daily `AUTO_UPDATE_SCHEDULE` time if set), the container:

- renews its stored sign-in. Entra hands back a new one each time, so it never goes stale as long as the container checks at least once every 90 days.
- requests a new **90-day** bulk token when the current one has 30 days or less left (Entra rejects lifetimes near the old 180-day maximum), builds `enroll.ppkg` from it, and rebuilds the injection archive. The archive's filename doesn't change, so iVentoy needs no re-binding.

You only sign in again if the stored sign-in is revoked: the account's password is reset, its sessions are revoked, it's disabled, a policy starts forcing periodic sign-in, or the container is off for more than 90 days. The log then shows a new code, and the current package keeps working meanwhile.

**Good to know.**

- **Each renewal creates a new `package_<id>@yourdomain` account** in Entra (about four a year), and devices joined with that package are registered to it. The enrollment account can't delete users, so tidy up old `package_*` accounts by hand once no build still uses them. They're harmless if left.
- **Secrets on disk:** the stored sign-in lives in `/config/provisioning/` (mode 700) and is included in your appdata backups. It can only create bulk tokens and join devices, not administer the tenant, which is why Global Admins are refused. **`injection.zip` contains the bulk token**, the same as any provisioning package, so anyone who can reach iVentoy's HTTP server can download it and join a device to your tenant. Keep PXE on a network you control.
- **How the package is built:** a `.ppkg` is a WIM. The container fills a byte-exact copy of what Windows Configuration Designer writes for *Accounts → Azure (Authority + BPRT)* and packs it with `wimlib`. Nothing else is in the package: no device name, accounts or OOBE settings.
- If you'd rather place your own `enroll.ppkg` under `injection/custom/`, leave this off. With it on, the managed package replaces a hand-placed one (the log notes it).

## Optional: let the container configure iVentoy

Give the container iVentoy's web UI password and it does the per-ISO clicking for you, through the same JSON API the web UI uses:

| Variable | Default | Meaning |
|---|---|---|
| `IVENTOY_WEBUI_PASSWORD` | *(empty)* | The password for iVentoy's web UI user `admin` (*Login Required* on; change it from the default `admin/admin` first). Empty = the container leaves iVentoy's image settings alone |
| `AUTO_INSTALL` | `menu` | `menu`: a PXE-booted machine shows the boot menu and waits for someone to pick the install. `auto`: `Windows11.iso` is the default entry and its first auto-install script starts by itself after 10 seconds |

With the password set, at every start and update check the container:

- **binds `injection.zip`** as the injection archive of every Windows ISO,
- **binds every file in the appdata `autoinstall/` folder** (`/config/autoinstall/`, e.g. your `autounattend.xml`) as an auto-install script of every Windows ISO, and removes scripts it bound whose file is gone. (iVentoy itself places the bound file at `X:\autounattend.xml` in WinPE, so no copy goes in the injection archive). An answer file that builds and runs `X:\pe.cmd` (Schneegans-generator files do) is bound as a copy in `/config/autoinstall-served/` that differs in one line. iVentoy's WinPE runs `wpeinit` before it attaches the ISO, and `wpeinit` already runs the answer file's commands. Unguarded, that early `pe.cmd` stops at *"Could not locate install.wim … Press any key"* and the install waits for a keypress. In the copy, the `pe.cmd` call skips just that first pass and runs normally once the Windows image is attached. Your file is never changed; the copy follows it,
- **applies `AUTO_INSTALL`**: in `auto` it sets the default boot entry, the default script and a 10-second countdown; switching back to `menu` undoes exactly those,
- **restarts PXE when needed.** iVentoy accepts these changes only while PXE is stopped, and it loads the archive and scripts into memory when PXE starts, so a rebuilt archive (a new driver, a renewed enrollment package) or an edited script is only served after a restart. The container stops PXE for a few seconds, applies the changes, and starts it again with your saved network settings. When nothing changed it leaves PXE alone. It also starts PXE if iVentoy's own auto-start didn't (with `AUTO_START_PXE=true`).

> ⚠️ **`AUTO_INSTALL=auto` wipes the disk of any machine that PXE-boots on that network**, with no keypress. Use it only on an isolated build network or VLAN. In `menu` mode nothing happens until someone chooses the install.

The API is undocumented. If a call fails, the container logs it and iVentoy keeps its current settings. Your answer file usually holds a local admin password, so keep it in appdata and out of any repository.

### Answer file from a Schneegans generator link

If you build your `autounattend.xml` with Christoph Schneegans' [unattend generator](https://schneegans.de/windows/unattend-generator/), you don't have to copy the file over at all. Paste the generator link into `AUTOUNATTEND_URL`. That's the address the generator's *Bookmark selection* button gives you, and the link it writes into the file's first comment.

| Variable | Default | Meaning |
|---|---|---|
| `AUTOUNATTEND_URL` | *(empty)* | Your generator link. The container generates `/config/autoinstall/autounattend.xml` from it (replacing a hand-placed one). The link holds your local admin password, so it's never logged; mask it |
| `AUTOUNATTEND_AUTO_UPDATE` | `true` | `true`: regenerate at each update check. `false`: generate once, and again only when the link changes. **Highly recommended with `WINDOWS_ISO_AUTO_UPDATE=true`**, since a new Windows build may need the generator's newest fixes |

At each check the container downloads the generator's output for your link (one request, about 66 KB) and compares it with the current file. **It only replaces the file when the output actually differs**, so an unchanged result triggers no archive rebuild and no PXE restart. If the site can't be reached or returns something that isn't an answer file, the current file stays. The generator is actively maintained and tracks new Windows releases, so regenerating picks up its fixes. The flip side: its changes reach your builds untested, the same as with the other auto-updates.

### Software at first logon

A freshly installed Windows reaches the sign-in screen with only its inbox drivers and none of the runtimes or software your apps need. The first-logon software stage closes that gap during the build, in this order: **drivers**, then **runtimes**, then **your software**. Everything is installed for all users. All settings are off and the software list is empty by default, so a stock container changes nothing.

#### Drivers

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
   - MSIX apps are downloaded straight from Microsoft's Store delivery service and **provisioned for all users**.
   - rg-adguard is the fallback for the download links.
3. A **vendor page** read at build time for the current download link (AMD).
4. A **fixed vendor link**, only as a last resort.

Downloads outside winget and the Store are checked for a valid signature from the expected publisher before they run. The full list, with every package ID and match rule, is [`iventoy-software.json`](shared/software/iventoy-software.json); pull requests for more vendors are welcome.

#### Runtimes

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

#### Your software

The appdata folder's `software/` subfolder (`/config/software`) is where you add anything this container doesn't cover. On first start the container creates `software.txt` there with commented examples. It installs nothing until you uncomment or add a line:

```
winget:7zip.7zip                               # winget package: the current version every build
winget:Vendor.App | /S                         # ...with your own installer switches
store:9NBLGGH5R558                             # Microsoft Store product ID
https://example.com/download/latest/agent.msi  # download link (must carry a valid signature)
https://example.com/download/latest/setup.exe | /S
LineOfBusinessApp.msi | PROPERTY=value         # a file in this folder: sets its order and switches
office:Configuration.xml                       # Microsoft 365 Apps / Office (see below)
```

- **Dropped installers.** Any `.msi`, `.exe`, `.msix` or `.appx` in the folder installs too, after the listed lines, in name order (prefix names with `01-`, `02-` to set it). A `.mst` with the same name as an `.msi` is applied to it.
- **Silent switches.** MSI installs silently by itself. For an EXE, the switches are detected from the installer technology: WiX Burn, Inno Setup, NSIS, InstallShield and Advanced Installer. Give them after `|` for anything else; unrecognised EXEs are skipped with a note in the log. Squirrel installers install for one user only, so they're skipped.
- **Safety.** Every installer gets 30 minutes. One that waits on a hidden prompt is stopped so the build carries on. Downloads must carry a valid digital signature. Files you drop in the folder install even if unsigned, with a warning in the log.
- **Prefer winget and links over files.** They fetch the current version at build time, while a dropped file is frozen at whatever you put there. Dropped files also ride in the injection archive, which WinPE holds in memory, so keep them small. The container warns when the folder passes 1 GB.
- **Microsoft 365 Apps / Office.** Build a configuration with Microsoft's [Office Customization Tool](https://config.office.com/deploymentsettings), export it, and put the `.xml` in the folder. Any file name works, and so does a file written by hand or by another tool: what counts is the content. It installs with the dropped files (name order), or name it in the list as `office:<file>.xml` to choose when. At first logon the stage downloads the Office Deployment Tool's `setup.exe` from Microsoft's Office CDN (`officecdn.microsoft.com`, always the current version), checks that Microsoft signed it, and runs `setup.exe /configure` with your file, unchanged; Office itself downloads from Microsoft (2–3 GB) unless your file names a `SourcePath`. Up to 2 hours. Before setup runs, the file is checked against [Microsoft's configuration reference](https://learn.microsoft.com/microsoft-365-apps/deploy/office-deployment-tool-configuration-options) and its [product IDs](https://learn.microsoft.com/troubleshoot/microsoft-365-apps/office-suite-issues/product-ids-supported-office-deployment-click-to-run): every element and attribute must be one Microsoft documents, spelt and capitalised the same, and every value one it lists (channels, 32/64-bit, products, languages, apps to exclude, properties). The Office Deployment Tool silently ignores what it doesn't know, so a misspelt setting would install a different Office than the file asks for; a file that breaks a rule is not installed. The rules are in the `office` section of `iventoy-software.json`, and the container log runs the same check whenever the folder changes, so a bad file shows up as an `ERROR` before any device builds. The log also describes each file that passes and warns when it would show Office setup's window (set the installation display to **Off**), doesn't accept the license terms for users, or installs from a path devices must reach. Deploy Office from one place: if Intune or your RMM also deploys Microsoft 365 Apps, pick one.
- **Ninite** isn't supported directly. The free version is licensed for home use only and waits for a click when it finishes. A Ninite Pro installer works as a dropped file with `| /silent .`, and nearly everything Ninite offers is also on winget.

#### How the stage works

- **Where it runs.** The container puts `iventoy-software.ps1`, its catalog and your software folder in the injection archive (they land in `C:\Windows\Setup\Scripts` and `C:\Windows\Setup\Software`). It also inserts a call to the script as the **first** of the served answer file's FirstLogon commands. So it finishes before your own first-logon steps, such as enrollment and the final restart. This happens in the same served copy as the `pe.cmd` guard above; your file is never changed.
- **Requirements.** The web UI password, and an answer file with FirstLogon commands. Schneegans files have them, and with auto-logon they run unattended.
- **Never fails a build, never restarts mid-way.** Every step logs and moves on. Updates that need a restart (BIOS, firmware) finish at the build's own final restart. Without internet only the installers in your software folder run.
- **Time.** Installing the OSD module takes about 3 minutes, and the Windows Update sweep about 5–20. Vendor tools add roughly 10–30 more, including BIOS. `RUNTIMES=all` adds about 50 installs and, in testing, about 1 h 40 min (the DirectX web setup alone about 25 min, .NET Framework 3.5 about 15); `supported` is much shorter.
- **Always the latest.** Everything is downloaded on the device at build time, so a change in any of it reaches your builds untested, as with the other auto-updates.

**Built on other projects** (none of their code is in this image; credit for the work goes to them):
- [OSD PowerShell module](https://github.com/OSDeploy/OSD) (the engine behind OSDCloud), David Segura / Recast Software and contributors, GPL-3.0: Windows Update drivers, Dell and HP support checks, HP Image Assistant, OEM driver packs.
- [LSUClient](https://github.com/jantari/LSUClient), jantari, MIT: Lenovo updates.
- [Get-MSStoreInstaller](https://www.powershellgallery.com/packages/Get-MSStoreInstaller), MIT: Microsoft Store download links.
- [OEMScout](https://github.com/consigcody94/OEMScout), consigcody94, MIT: the approach for the vendor support checks. A young project worth watching for deeper integration later.

**Tested so far** (in a VM, every setting on): the firmware install block, Windows Update, the unknown-make path, a winget install for all users (Intel Driver & Support Assistant) and a Store app provisioned for all users (Samsung Update), every runtime in `RUNTIMES=all` (Visual C++ 2005 to 2015+, .NET Framework 3.5, VSTO, DirectX, .NET 3.1 to 11 including 32-bit and ASP.NET Core, Java 8 to 25), and each kind of software-list entry (winget, Store, a signed MSI link, a dropped NSIS EXE, an Office configuration file). The Dell, HP and Lenovo paths, the other consumer and chip tools, and the vendor-page download (AMD) still need real hardware; this section will say so as each one is confirmed.

Log: `C:\ProgramData\Build\Software.log` on the built device (Dell Command Update also writes `DellCommandUpdate.log` there, and each MSI a `msi-<name>.log`). Progress also shows in the console window during the auto-logon.

### Block software installs from firmware

Many motherboards and some laptops carry a program in their firmware that Windows runs at every boot: the *Windows Platform Binary Table* (WPBT). Vendors use it to install their utilities on a clean install, for example ASUS Armoury Crate, plus MSI and Gigabyte tools.

| Variable | Default | Meaning |
|---|---|---|
| `BLOCK_FIRMWARE_INSTALLERS` | `false` | `true`: Windows ignores the firmware's program, so only what you (or the software stage) install arrives |

- **How.** The served answer file's `pe.cmd` gets two more lines before its final reboot. They set Windows' own switch for this, `DisableWpbtExecution`, in the new installation's registry. It's written offline, so it's in place before Windows first boots.
- **Requirements.** The web UI password, and an answer file that installs through `pe.cmd` (Schneegans generator).
- **Side effect.** The same mechanism carries the persistence agent of anti-theft products such as **Absolute (Computrace)**. With this on, Windows won't run it, so leave it off on fleets that rely on Absolute.

## Volumes

| Container path | Contents |
|---|---|
| `/config/data` | iVentoy settings (`config.dat`), Pro license, release data files |
| `/config/user` | Auto-install scripts, `tftproot` |
| `/config/log` | iVentoy logs (also streamed to the container log) |
| `/config/cache` | The verified official iVentoy archive(s) |
| `/config/injection` | Built injection archive (`injection.zip`); `custom/` holds your custom injection content |
| `/config/autoinstall` | Auto-install scripts (e.g. `autounattend.xml`) the container binds to each Windows ISO when the web UI password is set |
| `/config/software` | Your software: `software.txt` and installer files for the first-logon software stage |
| `/config/provisioning` | Enrollment-package state: the stored sign-in (secret), `package.json` (current token's account and expiry), and the generated `enroll.ppkg` |
| `/iso` | ISO files (read-only is fine, unless the Windows ISO builder is enabled) |

**Permissions.** iVentoy runs as root in the container but with **no capabilities**, so it can't bypass file permissions:
- the appdata folder must be writable by root or by everyone. On Unraid, letting Docker create it (the default) is enough.
- ISO files must be readable by everyone. Unraid's share defaults already allow this.

If `/config` isn't writable, the container stops with an error that says so.

## Building it yourself

The image carries no iVentoy version, so there are no build args. Build from the repository root:

```
docker build -f iventoy/Dockerfile -t iventoy .
```

### Repository layout

| Folder | What's in it |
|---|---|
| `iventoy/` | The iVentoy image: its Dockerfile, the start-up script (`iventoy-entrypoint`), the web-API settings (`iventoy-config`) and the `/sys` preload library. |
| `shared/` | Everything that doesn't depend on iVentoy, so another image can reuse it: the Windows ISO, injection-archive and enrollment-package builders, `answerfile-build` (the served answer-file copy), and `software/` (the first-logon software stage). |
| `winpxe/` | The winpxe image (network installs of Windows without iVentoy): its Dockerfile, start-up script, the serving setup (`winpxe-stage`) and the network-boot log reader (`winpxe-watch`). Build with `docker build -f winpxe/Dockerfile -t winpxe .` |
| `unraid/` | The Unraid templates (`iventoy.xml`, `winpxe.xml`). Their URLs are fixed, because installed templates update from them. |
| `test/` | Checks that CI runs against the shared scripts. `bash test/answerfile/run.sh` checks `answerfile-build` locally (needs `xmlstarlet`). |
