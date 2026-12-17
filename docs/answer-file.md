# The install and the answer file

[← WIMguardium](../README.md)

- **Schneegans answer files** (they build and run `pe.cmd`) run as designed: WinPE runs the answer file's own `pe.cmd`, which finds `install.wim` on the share, partitions the disk, applies Windows, adds the drivers and the `$OEM$` payload, and restarts into the new Windows.
- **Other answer files** run through Windows Setup, which installs from the share. (A network-booted WinPE makes Setup look for a Windows Deployment Services server; the container clears the boot information it reads that from, once the share is connected, so Setup runs as it does from a USB stick. Setup carries the drivers WinPE loaded into the new Windows; not yet confirmed on Intel VMD hardware.)
- **No answer file:** Windows Setup runs interactively, installing from the share.

The answer file is `autounattend.xml` in `/config/autoinstall/`, or generated from your [Schneegans link](#answer-file-from-a-schneegans-generator-link). It picks the Windows edition to install. It is served as a copy with two additions: the [software stage's](software.md) first-logon command and the [firmware-installer block](firmware-software.md). Your file is never changed. Your answer file usually holds a local admin password, so keep it in appdata and out of any repository.

## Answer file from a Schneegans generator link

If you build your `autounattend.xml` with Christoph Schneegans' [unattend generator](https://schneegans.de/windows/unattend-generator/), you don't have to copy the file over at all. Paste the generator link into `AUTOUNATTEND_URL`. That's the address the generator's *Bookmark selection* button gives you, and the link it writes into the file's first comment.

| Variable | Default | Meaning |
|---|---|---|
| `AUTOUNATTEND_URL` | *(empty)* | Your generator link. The container generates `/config/autoinstall/autounattend.xml` from it (replacing a hand-placed one). The link holds your local admin password, so it's never logged; mask it |

At each update check the container downloads the generator's output for your link (one request, about 66 KB) and compares it with the current file. **It only replaces the file when the output actually differs**, so an unchanged result changes nothing that is served. If the site can't be reached or returns something that isn't an answer file, the current file stays. The generator is actively maintained and tracks new Windows releases, so regenerating picks up its fixes for new Windows builds.

