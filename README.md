# iventoy-docker

An unofficial container for [iVentoy](https://www.iventoy.com), the PXE server that network-boots ISO files.
It's built and tested for **Unraid**. It should run on any Linux Docker host, but YMMV elsewhere.

**Not affiliated with iVentoy or its author.** iVentoy is closed-source software © longpanda.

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
   - **ISO folder** `/mnt/user/isos/iVentoy` (read-only). Use a folder just for iVentoy: every ISO in it appears on the boot menu.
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

## Volumes

| Container path | Contents |
|---|---|
| `/config/data` | iVentoy settings (`config.dat`), Pro license, release data files |
| `/config/user` | Auto-install scripts, injection archives, `tftproot` |
| `/config/log` | iVentoy logs (also streamed to the container log) |
| `/config/cache` | The verified official archive(s) |
| `/iso` | ISO files (read-only is fine) |

**Permissions.** iVentoy runs as root in the container but with **no capabilities**, so it can't bypass file permissions:
- the appdata folder must be writable by root or by everyone. On Unraid, letting Docker create it (the default) is enough.
- ISO files must be readable by everyone. Unraid's share defaults already allow this.

If `/config` isn't writable, the container stops with an error that says so.

## Building it yourself

```
read -r v s < IVENTOY_VERSION
docker build --build-arg IVENTOY_VERSION=$v --build-arg IVENTOY_SHA256=$s -t iventoy .
```
