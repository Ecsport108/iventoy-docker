# Drivers for WinPE and custom files

[← WIMguardium](../README.md)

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
- Anything else, e.g. `$OEM$\$$\Setup\Scripts\enroll.ppkg` (or let the [enrollment package option](enrollment-package.md) manage that one), is served from the install share for `pe.cmd` to copy into the new Windows.

## Extra WinPE drivers

WinPE needs a network driver to reach the install share. Most onboard and common USB adapters work with WinPE's own drivers; some USB-C docks and USB Ethernet adapters don't, and WinPE stops at *"Could not reach the install share"*.

Put each extra driver, as its `.inf`, `.sys` and `.cat` files (Windows 10/11 x64), in its own subfolder: `injection/custom/$WinPEDriver$/<name>/`. The container picks them up for the next boot. Not every dock can network-boot: that depends on the laptop firmware supporting the dock's chip.

