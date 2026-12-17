# Software at first logon

[← WIMguardium](../README.md)

A freshly installed Windows reaches the sign-in screen with only its inbox drivers and none of the runtimes or software your apps need. The first-logon software stage closes that gap during the build, in this order: **drivers**, then **runtimes**, then **your software**. Everything is installed for all users. By default it installs Windows Update drivers, the manufacturer's business update tool and the supported runtimes; your software list starts empty.

The stage sets up a **baseline**: what every device needs before its first user signs in. Full post-install deployment (per-department apps, settings, ongoing updates) isn't this project's main job. The software folder can carry it, but your management tools do it better; see [Best practices](../README.md#best-practices).

## Drivers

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

Downloads outside winget and the Store are checked for a valid signature from the expected publisher before they run. The full list, with every package ID and match rule, is [`wimguardium-software.json`](../wimguardium/software/wimguardium-software.json); pull requests for more vendors are welcome.

## Runtimes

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

## Your software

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
- **Provisioning packages.** A `.ppkg` in the folder, such as an RMM's onboarding package, is applied with Windows' [`Install-ProvisioningPackage`](https://learn.microsoft.com/en-us/powershell/module/provisioning/install-provisioningpackage) (no prompts) **after everything else in the folder**, so the tool it hands over to takes over from a finished baseline. Its log is kept in `C:\ProgramData\Build\ppkg-<name>`. For ImmyBot, see [ImmyBot](immybot.md). The [Entra enrollment package](enrollment-package.md) has its own place and doesn't go here.
- **Silent switches.** MSI installs silently by itself. For an EXE, the switches are detected from the installer technology: WiX Burn, Inno Setup, NSIS, InstallShield and Advanced Installer. Give them after `|` for anything else; unrecognised EXEs are skipped with a note in the log. Squirrel installers install for one user only, so they're skipped.
- **Safety.** Every installer gets 30 minutes. One that waits on a hidden prompt is stopped so the build carries on. Downloads must carry a valid digital signature. Files you drop in the folder install even if unsigned, with a warning in the log.
- **Prefer winget and links over files.** They fetch the current version at build time, while a dropped file is frozen at whatever you put there. The folder is served from the install share, so large installers are fine.
- **Microsoft 365 Apps / Office.** Put a configuration file in the folder: one exported from Microsoft's [Office Customization Tool](https://config.office.com/deploymentsettings), or any file whose root element is `<Configuration>`. It installs with the dropped files (name order), or name it in the list as `office:<file>.xml` to choose when. At first logon the stage downloads the current [Office Deployment Tool](https://learn.microsoft.com/en-us/microsoft-365-apps/deploy/overview-office-deployment-tool) from Microsoft's Office CDN, checks that Microsoft signed it, and runs `setup.exe /configure` with your file, unchanged. What the file can set (source, channel, apps, languages) is in Microsoft's [configuration options](https://learn.microsoft.com/en-us/microsoft-365-apps/deploy/office-deployment-tool-configuration-options). Allow up to 2 hours. When setup fails, the build log shows its exit code and its own logs are kept in `C:\ProgramData\Build\Office`. The container log warns when a file would show Office setup's window (set the installation display to **Off**), doesn't accept the license terms for users, or installs from a path devices must reach.
- **Ninite** isn't supported directly. The free version is licensed for home use only and waits for a click when it finishes. A Ninite Pro installer works as a dropped file with `| /silent .`, and nearly everything Ninite offers is also on winget.

## How the stage works

- **Where it runs.** The container serves `wimguardium-software.ps1`, its catalog and your software folder with the install (they land in `C:\Windows\Setup\Scripts` and `C:\Windows\Setup\Software`). It also inserts a call to the script as the **first** of the served answer file's FirstLogon commands. So it finishes before your own first-logon steps, such as enrollment and the final restart. Your file is never changed.
- **Requirements.** An answer file with FirstLogon commands. Schneegans files have them, and with auto-logon they run unattended. Without them the stage doesn't run.
- **Never fails a build, never restarts mid-way.** Every step logs and moves on. Updates that need a restart (BIOS, firmware) finish at the build's own final restart. Without internet only the installers in your software folder run.
- **Time.** Installing the OSD module takes about 3 minutes, and the Windows Update sweep about 5–20. Vendor tools add roughly 10–30 more, including BIOS. `RUNTIMES=all` adds about 50 installs and, in testing, about 1 h 40 min (the DirectX web setup alone about 25 min, .NET Framework 3.5 about 15); `supported` is much shorter.
- **Always the latest.** Everything is downloaded on the device at build time, so a change in any of it reaches your builds untested.

**Tested so far** (in a VM, every setting on): the firmware install block, Windows Update, the unknown-make path, a winget install for all users (Intel Driver & Support Assistant) and a Store app provisioned for all users (Samsung Update), every runtime in `RUNTIMES=all` (Visual C++ 2005 to 2015+, .NET Framework 3.5, VSTO, DirectX, .NET 3.1 to 11 including 32-bit and ASP.NET Core, Java 8 to 25), and each kind of software-list entry (winget, Store, a signed MSI link, a dropped NSIS EXE, an Office configuration file). The Dell, HP and Lenovo paths, the other consumer and chip tools, and the vendor-page download (AMD) still need real hardware, and a provisioning package in the software folder (ImmyBot) still needs a real ImmyBot instance; this section will say so as each one is confirmed.

Log: `C:\ProgramData\Build\Software.log` on the built device (Dell Command Update also writes `DellCommandUpdate.log` there, and each MSI a `msi-<name>.log`). Progress also shows in the console window during the auto-logon.

