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
| iVentoy binaries in the image | **None.** The official archive is downloaded at first start and its SHA-256 verified | Bundled |
| Updates | A new image only after the new iVentoy version passes an automated test | Untested, or stalled |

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

| `IVENTOY_VERSION` | Behaviour |
|---|---|
| *(empty, recommended)* | The version this image was tested with |
| `latest` | The newest upstream release, checked at every start (untested) |
| `1.0.51` | That exact version (pin or roll back) |

Every day, GitHub Actions checks for a new iVentoy release. If there is one, it downloads and verifies the release, builds the image, and runs a [smoke test](test/smoke.sh) with the same restrictions as the template. Only if the test passes does it publish `:latest` and `:<version>`. The base image is rebuilt weekly for security patches.

On Unraid, image updates arrive the usual way: Docker tab "apply update", the Auto Update plugin, or Appdata Backup's "update containers after backup".

**Don't use iVentoy's in-app updater.** It bypasses the hash check and is undone at the next container start. Update the container instead.

Settings (`config.dat`), a Pro license file, `user/` and logs are kept across updates. iVentoy's own release files are replaced each time, the same as its own updater does.

## Optional: Windows 11 ISO builder (beta)

A convenience feature that keeps a current, **stock** Windows 11 install ISO in your `/iso` folder automatically, so you don't download it by hand. It's **off by default**; set `WINDOWS_ISO` to turn it on.

> **Beta, best-effort, no guarantees.** It relies on undocumented Microsoft catalog behaviour and may break at any Windows release. It produces *unmodified* Microsoft media — it doesn't touch the image, and you are responsible for your own Windows licensing.

How it works: at each container start (and, optionally, on a timer) it asks Microsoft's own Windows Update catalog for the current consumer Windows 11 ESD, downloads it, verifies its SHA-256, and reconstructs a bootable ISO entirely in userspace (`wimlib-imagex` + `xorriso`) — keeping the media's own Microsoft-signed UEFI/BIOS boot files, so Secure Boot is unaffected. If the ISO it would build is already present, it does nothing.

| Variable | Default | Meaning |
|---|---|---|
| `WINDOWS_ISO` | *(empty = off)* | `latest` keeps the newest release present; a pin like `26H2` is built once and then preserved |
| `WINDOWS_ISO_FILENAME` | *(empty)* | Fixed output name (no extension), e.g. `Windows11`. The file is replaced in place, so **iVentoy needs no re-binding** when a new build lands. Empty → a release-stamped name |
| `WINDOWS_ISO_DELETE_OLD` | `false` | `true` removes the builder's *own* superseded ISOs (never a hand-placed one). With a fixed name, this leaves exactly one Windows ISO |
| `WINDOWS_ISO_LANG` | `en-us` | Media language |
| `WINDOWS_ISO_SCHEDULE` | *(empty)* | Empty → build once per container start. `24h`/`12h`/`7d`/seconds → also rebuild on a timer |
| `WINDOWS_ISO_WORK` | `/config/winiso-work` | Scratch dir. Needs ~16 GB free *during* a build; emptied afterward |

**"Always newest" recipe:** `WINDOWS_ISO=latest`, `WINDOWS_ISO_FILENAME=Windows11`, `WINDOWS_ISO_DELETE_OLD=true` → your `/iso` always holds one file, `Windows11.iso`, tracking the latest build, with nothing to change in iVentoy.

Notes:
- `/iso` must be mapped **read-write** for this.
- The first build downloads a multi-GB ESD and takes a while; it runs in the background, so iVentoy starts and serves immediately.
- Because this toolchain can't write UDF, an oversized `install.wim` is split into `install.swm` parts (<4 GiB each). Windows Setup auto-detects the split set — the installed OS is identical.
- The builder only runs at container start (plus any timer), so a nightly container restart already keeps `latest` fresh.

## Optional: Windows driver-injection builder (beta)

For unattended Windows installs on modern Intel machines, WinPE often can't see the NVMe disk until the **Intel VMD/RST storage driver** is loaded. iVentoy's *injection* feature solves this by extracting an archive into WinPE (`X:\`) at boot. This builder assembles that archive for you: it **pulls the current Intel VMD/RST driver straight from Intel's download CDN**, extracts it in userspace, and merges it with your own injection content into one `.zip`. Off by default; set `INJECTION_BUILD=true`.

> **Beta, best-effort, no guarantees.** It relies on Intel's undocumented download-redirect behaviour and the internal packing of `SetupRST.exe`; either can change at any Intel release. It stages *unmodified* Intel driver files.

How it works: for each Intel download **page id** you list, it resolves that page's *current* driver via Intel's `cdrdv2` content redirect, downloads `SetupRST.exe`, and extracts the `.inf/.sys/.cat` (via `7z`, twice — the driver is a zip embedded in the installer's PE). It stages those under `$WinPEDriver$\` (WinPE auto-loads anything there) and copies your `--src` content in at the archive root. If nothing changed, it does nothing.

| Variable | Default | Meaning |
|---|---|---|
| `INJECTION_BUILD` | `false` | `true` builds the injection archive at start |
| `INJECTION_SRC` | *(empty)* | A mounted folder of **your** injection content — `enroll.ppkg`, an `$OEM$` tree, an `autounattend.xml` fallback — copied in at the archive root. Empty = drivers-only archive |
| `INJECTION_FILENAME` | `injection` | Output basename → `/config/injection/injection.zip`. Bind it once in iVentoy; it's replaced in place after that |
| `INJECTION_PAGES` | `19755,19512,849936,920456` | Comma-separated Intel download page id(s); each auto-tracks its current version. The default covers **every** Intel client generation so the right driver is present regardless of machine age (see the table below). Trim it to just your generation(s) for a smaller archive |
| `INJECTION_SCHEDULE` | *(empty)* | Empty → build once per start. `24h`/`7d`/seconds → also rebuild on a timer |
| `INJECTION_OUT_DIR` | `/config/injection` | Where the archive is written |

Default driver coverage (one Intel download page per generation; each auto-tracks its current version):

| Page id | Covers | Driver |
|---|---|---|
| `19755` | 8th / 9th Gen | `iaStorAC` + `iaAHCIC` (SATA RAID / AHCI) |
| `19512` | 10th / 11th Gen | `iaStorAC` + `iaAHCIC` |
| `849936` | 12th–15th Gen + Core Ultra Series 1/2 | `iaStorVD` (VMD) |
| `920456` | Core Ultra Series 3 | `iaStorVD21` (VMD) |

WinPE loads every staged driver but only the one matching the booting machine binds, so stacking all generations is safe. VMD exists only on 11th-Gen-and-newer; the 8th–11th-Gen packages are the older SATA-RAID driver, relevant only if that firmware is in RAID mode. To find another page's id, open its driver page on Intel's site — the id is the number in the URL (`…/download/<id>/…`).

Notes:
- The archive layout produced is `$WinPEDriver$\rst-<id>\…` (drivers) plus everything from your `INJECTION_SRC`. That matches the WinPE/`$OEM$` conventions Windows Setup expects.
- **You still bind the archive once** per Windows ISO in iVentoy's *Image Management* page. Because the filename is stable and replaced in place, iVentoy picks up new builds with no re-binding.
- If Intel changes `SetupRST.exe`'s packing, the build fails safe — it logs and keeps the last-good archive.

## Volumes

| Container path | Contents |
|---|---|
| `/config/data` | iVentoy settings (`config.dat`), Pro license, release data files |
| `/config/user` | Auto-install scripts, injection archives, `tftproot` |
| `/config/log` | iVentoy logs (also streamed to the container log) |
| `/config/cache` | The verified official archive(s) |
| `/iso` | ISO files (read-only is fine, unless the Windows ISO builder is enabled) |

**Permissions.** iVentoy runs as root in the container but with **no capabilities**, so it can't bypass file permissions:
- the appdata folder must be writable by root or by everyone. On Unraid, letting Docker create it (the default) is enough.
- ISO files must be readable by everyone. Unraid's share defaults already allow this.

If `/config` isn't writable, the container stops with an error that says so.

## Building it yourself

```
read -r v s < IVENTOY_VERSION
docker build --build-arg IVENTOY_VERSION=$v --build-arg IVENTOY_SHA256=$s -t iventoy .
```
