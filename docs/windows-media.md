# Windows 11 from Microsoft

[← WIMguardium](../README.md)

The container keeps the files a network install needs from the current Windows 11 release, so you don't download anything by hand. Microsoft's catalog only ever serves the *current* release, so there's no release to pick, only which media.

It asks Microsoft's own Windows Update catalog for the current Windows 11 ESD, downloads it, verifies its SHA-256, and takes out what the install needs, entirely in userspace with `wimlib`: the UEFI boot files, `boot.wim` (Windows PE and Windows Setup) and `install.wim`. They go to `/config/windows`, which is replaced whole when Microsoft ships a newer build. The files are *unmodified* Microsoft files; you are responsible for your own Windows licensing.

| Variable | Default | Meaning |
|---|---|---|
| `WINDOWS_MEDIA` | `consumer` | `consumer`: Microsoft's consumer media (Home, Pro, Education, and their N and other variants). `enterprise`: Microsoft's business media (Enterprise, Pro, Education, and their variants). Changing it downloads the other media |
| `WINDOWS_LANG` | `en-us` | Media language |

`install.wim` carries every edition of its media, and your answer file picks the one to install. The share serves it as a link, not a second copy.

The download takes a while the first time (about 6 GB); it runs in the background, and the container starts serving as soon as it's done. It relies on Microsoft's Windows Update catalog, which isn't a documented interface. If a build fails, the current files stay and the log says why.

Need an ISO for a USB stick? Get it from [Microsoft](https://www.microsoft.com/software-download/windows11): WIMguardium doesn't make ISOs.

