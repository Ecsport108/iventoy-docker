# Your own ISO

[← WIMguardium](../README.md)

Put one `.iso` in the `/iso` folder and the container serves it instead of the files it downloads; the Windows download stays idle while it's there. Remove it to go back. Keep only one ISO in the folder. Two kinds work:

- **A Windows install ISO** (with `sources/install.wim`, `.esd` or `.swm`), e.g. one made with your own tools. Everything described here applies to it as to the downloaded files: the answer file, drivers, the enrollment package and the first-logon software stage.
- **A WinPE with a deployment of its own** (no install image), such as OSDCloud. The container serves its WinPE over the network and lets it run its own startup. It loads your [WinPE drivers](drivers.md) and the Intel storage drivers first, then runs the image's `startnet.cmd` as WinPE would. The image's own tool then decides what happens, so WIMguardium's answer file, first-logon software stage, enrollment package and firmware-installer block don't apply. (A WinPE with its own `winpeshl.ini` is served unchanged, without the extra drivers.)

Network boot itself is the same for both: proxy DHCP, Microsoft's signed boot managers with the [Secure Boot fallback](boot-managers.md), and the [menu or zero-touch](../README.md#environment-variables) start.

## Example: OSDCloud

[OSDCloud](https://www.osdcloud.com) (David Segura / Recast Software) builds a WinPE that downloads Windows from Microsoft and deploys it with the OEM's driver pack, Autopilot settings and more. You don't need it to use WIMguardium, but if you deploy with OSDCloud, WIMguardium can network-boot it with Secure Boot on:

1. Build an OSDCloud ISO as [OSDCloud's setup guide](https://www.osdcloud.com/osdcloud-v1/osdcloud/setup) describes.
2. Put `OSDCloud.iso` (from the workspace folder) in `/iso`. The log shows `serving OSDCloud.iso (its own OSDCloud deployment)`.
3. Network-boot a device: OSDCloud starts as it does from a USB stick.

Tested in a VM with Secure Boot on (2011 and 2023 certificates): an OSDCloud 26.12.14.1 zero-touch ISO network-booted, downloaded Windows 11 26H2 Pro from Microsoft, applied it, and the device started Windows setup (OOBE) from its own disk.

Good to know:
- **Only the WinPE is served.** Content kept *beside* WinPE on OSDCloud media (`OSDCloud\OS`, `OSDCloud\DriverPacks` and the like on a USB stick) isn't reachable over the network, so WinPE needs internet access and downloads Windows and driver packs from their sources. Settings that `Edit-OSDCloudWinPE` puts *inside* WinPE (the workspace's `Config` folder, e.g. Autopilot profiles) work as usual.
- **Network drivers.** OSDCloud's WinPE comes from the Windows ADK, which has fewer network drivers than the Windows Setup WinPE that WIMguardium normally serves. If OSDCloud keeps saying *"IP address not yet assigned by DHCP"*, WinPE has no driver for the network adapter. Add it to OSDCloud's WinPE (`Edit-OSDCloudWinPE -CloudDriver *` adds the common vendor network and storage packs) or to WIMguardium's [WinPE drivers](drivers.md#extra-winpe-drivers): WIMguardium loads those before OSDCloud starts.
- **OSDCloud does the deployment:** it wipes and partitions the disk, applies Windows, adds drivers, and handles Autopilot, provisioning packages and OOBE its own way. WIMguardium's answer file, software stage, enrollment package and firmware-installer block aren't used.
- **Zero-touch:** `AUTO_INSTALL=auto` with an OSDCloud image that starts without asking (e.g. `Edit-OSDCloudWinPE -StartOSDCloud '-ZTI'`) wipes the disk of any device that network-boots. Use it only on a build network.

