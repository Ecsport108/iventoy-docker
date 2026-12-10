# iventoy-docker

An unofficial container for [iVentoy](https://www.iventoy.com), the PXE server that network-boots ISO files.
It's built and tested for **Unraid**. It should run on any Linux Docker host, but YMMV elsewhere.

**Not affiliated with iVentoy or its author.** iVentoy is closed-source software © longpanda.

> I built this for my own use and I'm sharing it publicly in case it's useful to you. I'll maintain and support it as much as I reasonably can, but it comes with no guarantees — **use at your own discretion.**

## Why this image

| | This image | Typical iVentoy images |
|---|---|---|
| Privileged mode | **No** | Required |
| Capabilities | **All dropped**, except `NET_BIND_SERVICE` with host networking (none at all with a dedicated IP) | All |
| `no-new-privileges` | Yes | No |
| iVentoy binaries in the image | **None.** The official archive is downloaded at start and its SHA-256 verified | Bundled |
| Updates | The container keeps the newest iVentoy (and, optionally, a current Windows ISO and Intel drivers) pulled and verified automatically | Manual, or stalled |

### How it avoids privileged mode

At startup iVentoy mounts a private, writable copy of `/sys` to read the host's hardware UUID, and that's the only reason it needs `CAP_SYS_ADMIN`.
A ~40-line preload library ([`src/nosysmount.c`](src/nosysmount.c)) answers that one `mkdir/mount/umount/rmdir` sequence by pointing iVentoy at the container's normal, **read-only** `/sys`.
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

A convenience feature that keeps a current, **stock** Windows 11 install ISO in your `/iso` folder automatically, so you don't download it by hand. It's **off by default**; set `WINDOWS_ISO=true` to turn it on. Microsoft's catalog only ever serves the *current* release, so there's no version to pick — just on/off, plus whether to chase newer builds.

> **Beta, best-effort, no guarantees.** It relies on undocumented Microsoft catalog behavior and may break at any Windows release. It produces *unmodified* Microsoft media — it doesn't touch the image, and you are responsible for your own Windows licensing.

How it works: it asks Microsoft's own Windows Update catalog for the current consumer Windows 11 ESD, downloads it, verifies its SHA-256, and reconstructs a bootable ISO entirely in userspace (`wimlib-imagex` + `xorriso`) — keeping the media's own Microsoft-signed UEFI/BIOS boot files, so Secure Boot is unaffected. The result is always `/iso/Windows11.iso`, replaced in place (so iVentoy never needs re-binding).

| Variable | Default | Meaning |
|---|---|---|
| `WINDOWS_ISO` | `false` | `true` builds `/iso/Windows11.iso` (the current release) |
| `WINDOWS_ISO_AUTO_UPDATE` | `true` | When `WINDOWS_ISO=true`: `true` rebuilds it as Microsoft ships newer builds; `false` keeps the one first built. Only applies when the builder is on |
| `WINDOWS_ISO_LANG` | `en-us` | Media language |

Checks run on each auto-update pass — see `AUTO_UPDATE_SCHEDULE` above. A rebuild happens only when a newer build exists (and only if `WINDOWS_ISO_AUTO_UPDATE=true`).

Notes:
- `/iso` must be mapped **read-write** for this.
- The first build downloads a multi-GB ESD and takes a while; it runs in the background, so iVentoy starts and serves immediately.
- Because this toolchain can't write UDF, an oversized `install.wim` is split into `install.swm` parts (<4 GiB each). Windows Setup auto-detects the split set — the installed OS is identical.

## Optional: Windows driver-injection builder (beta)

For unattended Windows installs on modern Intel machines, WinPE often can't see the NVMe disk until the **Intel RST/VMD storage driver** is loaded. iVentoy's *injection* feature solves this by extracting an archive into WinPE (`X:\`) at boot. This builder assembles that archive for you: it **pulls the current Intel RST/VMD driver straight from Intel's download CDN**, extracts it in userspace, and merges it with any custom files you provide into one `/config/injection/injection.zip`. Off by default; set `RST_DRIVERS=true`.

> **Beta, best-effort, no guarantees.** It relies on Intel's undocumented download-redirect behavior and the internal packing of `SetupRST.exe`; either can change at any Intel release. It stages *unmodified* Intel driver files.

How it works: for each Intel generation it covers, it resolves that generation's *current* driver via Intel's `cdrdv2` content redirect, downloads `SetupRST.exe`, and extracts the `.inf/.sys/.cat` (via `7z`, twice — the driver is a zip embedded in the installer's PE). It stages those under `$WinPEDriver$\` (WinPE auto-loads anything there) and copies your custom content in at the archive root. The archive is replaced in place, so iVentoy needs no re-binding.

**Custom content** goes in the appdata folder `injection/custom/` (i.e. `/config/injection/custom/` in the container). Anything there is merged into the archive — e.g. `enroll.ppkg` under `$OEM$\$$\Setup\Scripts`, an `autounattend.xml` fallback. **If that folder has files, the archive is built even when `RST_DRIVERS=false`** (a custom-only archive); with `RST_DRIVERS=true` the drivers are added too.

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

## Volumes

| Container path | Contents |
|---|---|
| `/config/data` | iVentoy settings (`config.dat`), Pro license, release data files |
| `/config/user` | Auto-install scripts, `tftproot` |
| `/config/log` | iVentoy logs (also streamed to the container log) |
| `/config/cache` | The verified official iVentoy archive(s) |
| `/config/injection` | Built injection archive (`injection.zip`); `custom/` holds your custom injection content |
| `/iso` | ISO files (read-only is fine, unless the Windows ISO builder is enabled) |

**Permissions.** iVentoy runs as root in the container but with **no capabilities**, so it can't bypass file permissions:
- the appdata folder must be writable by root or by everyone. On Unraid, letting Docker create it (the default) is enough.
- ISO files must be readable by everyone. Unraid's share defaults already allow this.

If `/config` isn't writable, the container stops with an error that says so.

## Building it yourself

The image carries no iVentoy version, so there are no build args:

```
docker build -t iventoy .
```
