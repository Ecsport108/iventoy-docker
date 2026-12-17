<#
wimguardium-software.ps1 -- first-logon software stage for unattended Windows builds served by
WIMguardium: drivers, runtimes, your own software, then your provisioning packages.

Runs once, from the answer file's FirstLogon commands (WIMguardium inserts the call
ahead of the answer file's own first-logon commands, so it finishes before them, the
final restart included). It never fails the build and never restarts the machine: every step
logs and moves on. Everything is installed for all users.

  (always)            1. every applicable driver Windows Update offers (the baseline)
  -Oem business       2. the OEM's business update tool where the model supports it, run
                         unattended: Dell Command Update, HP Image Assistant, Lenovo updates
                         (LSUClient, plus Lenovo System Update on Think models); otherwise the
                         model's OEM driver pack if one exists
  -Oem all            3. as business, plus the OEM's consumer tool (wimguardium-software.json) where
                         no business tool supports the model. Most consumer tools cannot run
                         updates unattended, so they are installed for the user to run.
  -Oem none              no OEM tools or driver packs
  -Chip               4. the chip vendors' driver tools (Intel, NVIDIA, AMD; wimguardium-software.json)
  -Runtimes supported 5. runtimes still supported by their makers: Visual C++ 2015 and later,
                         every supported .NET (Desktop x64 + x86, ASP.NET Core), .NET Framework
                         3.5, and every Java LTS Eclipse Temurin ships (JRE)
  -Runtimes all          as supported, plus runtimes old software may still need, each one
                         side by side with the newer ones: Visual C++ 2005-2013, retired .NET
                         releases back to 3.1, DirectX 9 (June 2010), the Visual Studio Tools
                         for Office runtime. Most get no more security fixes.
  -Runtimes none         no runtimes
  -Software           6. your software: C:\Windows\Setup\Software\software.txt (winget, Store
                         and download lines) and any installers dropped next to it
  -Provisioning      7. your provisioning packages: C:\Windows\Setup\Provisioning\*.ppkg, the
                         Entra enrollment package first (then the join is confirmed), the rest
                         in name order; each is deleted once applied (they carry tokens or keys)
  -Include NAME       install these wimguardium-software.json entries whatever the hardware (testing)

Built on other projects, downloaded at run time and not part of this one:
  OSD module (OSDCloud), David Segura / Recast Software, GPL-3.0  https://github.com/OSDeploy/OSD
  LSUClient, jantari, MIT                                         https://github.com/jantari/LSUClient
  Get-MSStoreInstaller (Store download links), HJA, MIT           https://www.powershellgallery.com/packages/Get-MSStoreInstaller
Support checks follow OEMScout (consigcody94, MIT, https://github.com/consigcody94/OEMScout).

Log: C:\ProgramData\Build\Software.log
#>
[CmdletBinding()]
param(
    [ValidateSet('none', 'business', 'all')][string]$Oem = 'business',
    [switch]$Chip,
    [ValidateSet('none', 'supported', 'all')][string]$Runtimes = 'supported',
    [switch]$Software,
    [switch]$Provisioning,
    [string[]]$Include = @()
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$LogDir = 'C:\ProgramData\Build'
$Work = Join-Path $env:windir 'Temp\wimguardium-software'
$SoftDir = Join-Path $env:windir 'Setup\Software'
$ProvDir = Join-Path $env:windir 'Setup\Provisioning'
New-Item -Path $LogDir, $Work -ItemType Directory -Force | Out-Null
Start-Transcript -Path (Join-Path $LogDir 'Software.log') -Append | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Step([string]$Message) { Write-Host "[$(Get-Date -Format HH:mm:ss)] $Message" -ForegroundColor Cyan }
function Done {
    Remove-Item -Path $Work -Recurse -Force -ErrorAction SilentlyContinue
    Step 'Software stage finished.'; Stop-Transcript | Out-Null; exit 0
}

# Define one function from a script file in the global scope, without running the rest
# of the file (OSD helper scripts and Get-MSStoreInstaller execute code at load time).
# Files are read as UTF-8 (PowerShell 5.1 misreads UTF-8 files without a BOM).
function Import-FunctionFrom([string]$Path, [string]$Name) {
    $errs = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput([IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8), [ref]$null, [ref]$errs)
    $def = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true) | Select-Object -First 1
    if (-not $def) { return $false }
    . ([scriptblock]::Create(($def.Extent.Text -replace '^\s*function\s+', 'function global:')))
    return $true
}
# Same, for a function anywhere in the OSD module (found by name, so a moved file still works).
function Import-OsdFunction([string]$Name) {
    if (Get-Command $Name -ErrorAction SilentlyContinue) { return $true }
    $hit = Get-ChildItem -Path (Get-Module OSD).ModuleBase -Recurse -Include *.ps1, *.psm1 -File -ErrorAction SilentlyContinue |
        Select-String -Pattern "^\s*function\s+$([regex]::Escape($Name))\b" -List | Select-Object -First 1
    if ($hit -and (Import-FunctionFrom $hit.Path $Name)) { return $true }
    Step "OSD function $Name not found in this OSD release"; return $false
}

function Get-File([string]$Url, [string]$OutFile, [string]$Referer) {
    $h = @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' }
    if ($Referer) { $h['Referer'] = $Referer }
    Invoke-WebRequest -Uri $Url -OutFile $OutFile -Headers $h -UseBasicParsing -TimeoutSec 900 -ErrorAction Stop
}
# Download that continues a partial file (HTTP Range) instead of starting over. Throws when
# the server refuses (e.g. 403 from an expired link) or the transfer stops short.
function Save-Resumable([string]$Url, [string]$OutFile) {
    $have = if (Test-Path -LiteralPath $OutFile) { (Get-Item -LiteralPath $OutFile).Length } else { [long]0 }
    $rq = [Net.HttpWebRequest]::Create($Url)
    $rq.UserAgent = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)'; $rq.Timeout = 60000; $rq.ReadWriteTimeout = 120000
    if ($have) { $rq.AddRange([long]$have) }
    try { $rs = $rq.GetResponse() }
    catch [Net.WebException] {
        if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 416) { return }   # already complete
        throw
    }
    try {
        $append = $have -and [int]$rs.StatusCode -eq 206
        $total = if ($append -and $rs.Headers['Content-Range'] -match '/(\d+)$') { [long]$Matches[1] } elseif ($rs.ContentLength -ge 0) { $rs.ContentLength } else { -1 }
        $out = New-Object IO.FileStream($OutFile, $(if ($append) { [IO.FileMode]::Append } else { [IO.FileMode]::Create }), [IO.FileAccess]::Write)
        try { $rs.GetResponseStream().CopyTo($out, 1MB) } finally { $out.Close() }
    }
    finally { $rs.Close() }
    $now = (Get-Item -LiteralPath $OutFile).Length
    if ($total -ge 0 -and $now -ne $total) { throw "stopped at $now of $total bytes" }
}
# PowerShell Gallery calls have no time limit of their own, so one stalled request (seen in
# testing) would hold the build forever. Each runs as a background job, stopped after $Minutes
# and tried again, up to $Tries times; throws the last error when every try failed.
function Invoke-Gallery([string]$What, [scriptblock]$Command, [object[]]$Arguments = @(), [int]$Minutes = 10, [int]$Tries = 3) {
    $err = $null
    for ($t = 1; $t -le $Tries; $t++) {
        $job = Start-Job -ScriptBlock $Command -ArgumentList $Arguments
        if (Wait-Job $job -Timeout ($Minutes * 60)) {
            try { Receive-Job $job -ErrorAction Stop | Out-Null; Remove-Job $job -Force; return }
            catch { $err = $_.Exception.Message }
        }
        else { Stop-Job $job; $err = "no answer within $Minutes minutes" }
        Remove-Job $job -Force -ErrorAction SilentlyContinue
        if ($t -lt $Tries) { Step "  $What`: $err; trying again ($($t + 1) of $Tries)" }
    }
    throw $err
}
# Authenticode: valid, and (when given) signed by the expected publisher.
function Test-Signed([string]$File, [string]$Signer) {
    $s = Get-AuthenticodeSignature -FilePath $File
    if ($s.Status -ne 'Valid') { Step "  signature of $(Split-Path $File -Leaf): $($s.Status)"; return $false }
    if ($Signer -and $s.SignerCertificate.Subject -notmatch $Signer) { Step "  $(Split-Path $File -Leaf) is signed by $($s.SignerCertificate.Subject), expected $Signer"; return $false }
    return $true
}
# Runs an installer and waits, at most $Minutes: one that waits on a hidden prompt is
# stopped (with its child processes) so the build carries on.
function Invoke-Installer([string]$File, [string]$Arguments, [int]$Minutes = 30, [int[]]$OkCodes = @()) {
    Step "  running $(Split-Path $File -Leaf) $Arguments"
    $sp = @{ FilePath = $File; PassThru = $true }
    if ($Arguments) { $sp.ArgumentList = $Arguments }
    $p = Start-Process @sp
    $null = $p.Handle   # keeps the exit code readable once it ends (PowerShell 5.1)
    if (-not $p.WaitForExit($Minutes * 60000)) {
        & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null
        Step "  still running after $Minutes minutes (probably waiting for input); stopped it"
        return $false
    }
    $code = $p.ExitCode
    $ok = $code -in (@(0, 3010, 1641) + $OkCodes)
    Step "  exit code $code$(if ($code -in 3010, 1641) { ' (restart needed; it happens at the end of the build)' })"
    return $ok
}

# ---------------------------------------------------------------- winget
$script:WingetShown = $false
# winget.exe of the newest registered App Installer. Looked up for every install: the Store
# updates App Installer in the background after the first sign-in, which moves winget.exe
# to a new folder (and cancels an install that is running at that moment).
function Get-Winget {
    $family = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'
    $wg = $null
    # On a fresh install the Store registers App Installer some time after the first
    # sign-in; register it now (Microsoft's documented fix) and wait briefly.
    for ($i = 0; $i -lt 12; $i++) {
        $pkg = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
        $exe = if ($pkg) { Join-Path $pkg.InstallLocation 'winget.exe' }
        if ($exe -and (Test-Path $exe)) { $wg = $exe; break }
        if ($i -eq 0) { try { Add-AppxPackage -RegisterByFamilyName -MainPackage $family -ErrorAction Stop } catch { } }
        Start-Sleep -Seconds 10
    }
    if (-not $wg) { Step 'winget is not available on this device' }
    elseif (-not $script:WingetShown) { Step "winget $(& $wg --version)"; $script:WingetShown = $true }
    return $wg
}
# One winget run, at most $Minutes (an installer waiting on a hidden prompt is stopped with
# its child processes). Returns the exit code; $null when winget could not be started, -1
# when it was stopped.
function Invoke-Winget([string[]]$Arguments, [int]$Minutes = 45) {
    $wg = Get-Winget; if (-not $wg) { return $null }
    # Quote arguments with spaces or quotes (Start-Process joins them as they are).
    $line = ($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } }) -join ' '
    $out = Join-Path $Work ('winget-' + [guid]::NewGuid().ToString('N') + '.txt')
    try { $p = Start-Process -FilePath $wg -ArgumentList $line -NoNewWindow -PassThru -RedirectStandardOutput $out -ErrorAction Stop }
    catch { Step "  winget could not run: $($_.Exception.Message)"; return $null }
    $null = $p.Handle   # keeps the exit code readable once it ends (PowerShell 5.1)
    $done = $p.WaitForExit($Minutes * 60000)
    if (-not $done) { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null; [void]$p.WaitForExit(30000) }
    # Keep winget's messages in the log, without its spinner and progress bars
    # (block characters, and the same when misread as code page 437).
    $bars = '[{0}{1}]|{2}{3}' -f [char]0x2588, [char]0x2592, [char]0x393, [char]0xFB
    if (Test-Path $out) {
        Get-Content -Path $out -Encoding UTF8 | ForEach-Object { $_ -split "`r" } | ForEach-Object { $_.Trim() } |
            Where-Object { $_ -and $_ -notmatch '^[-\\|/]$' -and $_ -notmatch $bars } | Out-Host
        Remove-Item -Path $out -Force -ErrorAction SilentlyContinue
    }
    if (-not $done) { Step "  still running after $Minutes minutes (probably waiting for input); stopped it"; return -1 }   # failed, not retried
    return $p.ExitCode
}
# $Override: your installer switches in place of the package's silent ones. $Architecture /
# $InstallerType: pick one of the package's installers. $Force: install even when winget
# counts the package as installed (e.g. the x86 build next to the x64 one).
function Install-Winget([string]$Id, [string]$Override, [string]$Architecture, [string]$InstallerType, [switch]$Force) {
    $common = @('install', '--id', $Id, '--exact', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    if ($Override) { $common += @('--override', $Override) }
    if ($Architecture) { $common += @('--architecture', $Architecture) }
    if ($InstallerType) { $common += @('--installer-type', $InstallerType) }
    if ($Force) { $common += '--force' }
    Step "  winget install $Id$(if ($Architecture) { " ($Architecture)" }) (all users)$(if ($Override) { " with switches: $Override" })"
    $code = $null
    for ($try = 1; $try -le 2; $try++) {
        $code = Invoke-Winget ($common + @('--scope', 'machine'))
        # The package declares no machine-scope installer: retry with the package's default.
        if ($code -eq -1978335216) { Step '  no machine-scope installer declared; using the package default'; $code = Invoke-Winget $common }
        # Not started, or cancelled (E_ABORT) because App Installer was updating: once more.
        if ($try -eq 1 -and ($null -eq $code -or $code -eq -2147467260)) { Step '  winget was interrupted (App Installer updating?); trying again'; Start-Sleep -Seconds 20; continue }
        break
    }
    if ($null -eq $code) { Step '  winget did not run'; return $false }
    $ok = $code -in 0, -1978335189, -1978335135, -1978334967   # ok, no newer version, already installed, restart needed
    Step ("  winget exit code 0x{0:X8}" -f $code)
    return $ok
}

# ---------------------------------------------------------------- Microsoft Store
# Installer-based Store apps: the Store's own package manifest gives the vendor's current
# installer link and silent switches. MSIX apps: Get-MSStoreInstaller gets the package and
# framework files straight from Microsoft's Store delivery service (rg-adguard as fallback),
# and they are provisioned for all users (current and future accounts).
function Install-StoreApp([string]$Id, [string]$Signer) {
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
    try { $prod = Invoke-RestMethod -Uri "https://storeedgefd.dsx.mp.microsoft.com/v9.0/products/$($Id)?market=US&locale=en-us&deviceFamily=Windows.Desktop" -TimeoutSec 60 -ErrorAction Stop }
    catch { Step "  Store product $Id not found ($($_.Exception.Message))"; return $false }
    if (-not $prod.Payload.Skus[0].FulfillmentData) {
        try {
            $man = Invoke-RestMethod -Uri "https://storeedgefd.dsx.mp.microsoft.com/v9.0/packageManifests/$Id" -TimeoutSec 60 -ErrorAction Stop
            $ins = @($man.Data.Versions[0].Installers | Where-Object { $_.Architecture -in $arch, 'x86', 'neutral' })
            $pick = @($ins | Where-Object { $_.InstallerLocale -match '^en' }) + $ins | Select-Object -First 1
            if (-not $pick) { Step "  no $arch installer for Store product $Id"; return $false }
            $file = Join-Path $Work ([IO.Path]::GetFileName(([uri]$pick.InstallerUrl).AbsolutePath))
            Step "  Store installer: $($pick.InstallerUrl)"
            Get-File $pick.InstallerUrl $file
            if (-not (Test-Signed $file $Signer)) { return $false }
            return (Invoke-Installer $file $pick.InstallerSwitches.Silent)
        }
        catch { Step "  Store installer failed: $($_.Exception.Message)"; return $false }
    }
    # MSIX / APPX
    $files = @(Get-StorePackageFiles $Id $arch)
    if (-not $files) { return $false }
    $main = @($files | Where-Object { -not $_.Framework })
    $deps = @($files | Where-Object { $_.Framework })
    if ($main.Count -ne 1) { Step "  could not tell the app package from its frameworks ($($main.Count) candidates)"; return $false }
    foreach ($f in $files) {
        $path = Join-Path $Work $f.FileName
        $got = $false; $why = 'no link answered'
        # Store links are signed and expire, so a slow download can outlive its link (HTTP 403).
        # Then ask the Store for fresh links to the same file and continue where it stopped.
        for ($try = 1; $try -le 4 -and -not $got; $try++) {
            if ($try -gt 1) {
                Step "  $($f.FileName): download stopped ($why); fresh links from the Store, try $try of 4"
                $fresh = @(Get-StorePackageFiles $Id $arch | Where-Object { $_.Name -eq $f.Name }) | Select-Object -First 1
                if ($fresh) {
                    # The Store can answer with another version between calls: start that file anew.
                    if ($fresh.FileName -ne $f.FileName) {
                        Step "  the Store now offers $($fresh.FileName) instead; downloading that"
                        Get-ChildItem -Path "$path.*.part" -ErrorAction SilentlyContinue | Remove-Item -Force
                        $f.FileName = $fresh.FileName; $f.Version = $fresh.Version
                        $path = Join-Path $Work $f.FileName
                    }
                    $f.Urls = $fresh.Urls
                }
            }
            # Each file has two links: the package itself and a small metadata cabinet. App
            # packages are zip files, so keep the download that starts with "PK". Each link's
            # partial download is kept apart (by host), so a resume never mixes the two.
            foreach ($u in $f.Urls) {
                $part = "$path.$(([uri]$u).Host).part"
                try { Save-Resumable $u $part }
                catch { $why = $_.Exception.Message; continue }
                $fs = [IO.File]::OpenRead($part); $b = New-Object byte[] 2; [void]$fs.Read($b, 0, 2); $fs.Close()
                if ($b[0] -eq 0x50 -and $b[1] -eq 0x4B) { Move-Item -LiteralPath $part -Destination $path -Force; $got = $true; break }
                Remove-Item -LiteralPath $part -Force
            }
        }
        Get-ChildItem -Path "$path.*.part" -ErrorAction SilentlyContinue | Remove-Item -Force
        if (-not $got) { Step "  could not download $($f.FileName) ($why)"; return $false }
        $f | Add-Member -NotePropertyName Path -NotePropertyValue $path -Force
    }
    try {
        Step "  provisioning $($main[0].FileName) for all users ($($deps.Count) framework package(s))"
        # Windows checks each package's signature itself; Store packages carry no license
        # file here, so -SkipLicense (works for free apps).
        $prov = @{ Online = $true; PackagePath = $main[0].Path; SkipLicense = $true; ErrorAction = 'Stop' }
        if ($deps) { $prov.DependencyPackagePath = @($deps | ForEach-Object Path) }
        Add-AppxProvisionedPackage @prov | Out-Null
        $name = ($main[0].FileName -split '_')[0]
        $p = Get-AppxProvisionedPackage -Online | Where-Object DisplayName -eq $name | Select-Object -First 1
        if ($p) { Step "  provisioned for all users: $($p.DisplayName) $($p.Version)" } else { Step "  $name is not in the provisioned package list" }
        return [bool]$p
    }
    catch { Step "  provisioning failed: $($_.Exception.Message)"; return $false }
}
# The newest app bundle plus the newest of each framework, for this architecture.
# Encrypted packages (.eappx, .emsixbundle...) install only through the Store and are skipped.
function Get-StorePackageFiles([string]$Id, [string]$Arch) {
    $list = @()
    try {
        if (-not (Get-Command Get-StoreURLS -ErrorAction SilentlyContinue)) {
            Invoke-Gallery 'Get-MSStoreInstaller' { param($p) Save-Script -Name Get-MSStoreInstaller -Path $p -Repository PSGallery -Force -ErrorAction Stop } $Work
            foreach ($fn in 'Get-CookieXML', 'Get-WUIDReqXML', 'Get-FE3FileXML', 'Get-StoreURLS') { [void](Import-FunctionFrom (Join-Path $Work 'Get-MSStoreInstaller.ps1') $fn) }
        }
        $list = @(Get-StoreURLS -ProductNumber $Id -Architecture $Arch | Where-Object { $_.FileName } | ForEach-Object { [pscustomobject]@{ FileName = $_.FileName; Urls = @($_.URLS) } })
        Step "  Microsoft Store delivery: $($list.Count) file(s)"
    }
    catch { Step "  Microsoft Store delivery lookup failed: $($_.Exception.Message)" }
    if (-not $list) {
        try {
            $r = Invoke-WebRequest -Uri 'https://store.rg-adguard.net/api/GetFiles' -Method Post -UseBasicParsing -TimeoutSec 60 -ErrorAction Stop `
                -Body @{ type = 'ProductId'; url = $Id; ring = 'RP'; lang = 'en-US' }
            $list = @([regex]::Matches($r.Content, '<a href="(?<u>[^"]+)"[^>]*>(?<n>[^<]+)</a>') | ForEach-Object { [pscustomobject]@{ FileName = $_.Groups['n'].Value; Urls = @([System.Net.WebUtility]::HtmlDecode($_.Groups['u'].Value)) } })
            Step "  rg-adguard: $($list.Count) file(s)"
        }
        catch { Step "  rg-adguard lookup failed: $($_.Exception.Message)" }
    }
    # Name_Version_Arch_ResourceId_PublisherId[_guid].ext
    $parsed = foreach ($f in $list) {
        if ($f.FileName -notmatch '^(?<name>[^_]+)_(?<ver>[\d.]+)_(?<arch>[^_]+)_[^_]*_[^_.]+(_[0-9a-f-]{36})?\.(?<ext>\w+)$') { continue }
        $m = $Matches.Clone()
        if ($m.ext -match '^e') { continue }
        if ($m.arch -notin $Arch, 'neutral') { continue }
        # The real package's link carries the file's GUID; try it first.
        $guid = if ($f.FileName -match '_([0-9a-f-]{36})\.\w+$') { $Matches[1] }
        $urls = @($f.Urls | Sort-Object { -not ($guid -and $_ -match [regex]::Escape($guid)) })
        [pscustomobject]@{ Name = $m.name; Version = [version]$m.ver; FileName = $f.FileName; Urls = $urls
                           Framework = ($m.name -like 'Microsoft.*' -and $m.ext -match '^(appx|msix)$') }
    }
    $parsed | Group-Object Name | ForEach-Object { $_.Group | Sort-Object Version -Descending | Select-Object -First 1 }
}

# ---------------------------------------------------------------- vendor pages / links
function Install-FromWeb($Source) {
    try {
        $url = $Source.url
        if ($Source.page) {
            $html = (Invoke-WebRequest -Uri $Source.page -UseBasicParsing -TimeoutSec 60 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' } -ErrorAction Stop).Content
            $m = [regex]::Match($html, $Source.pattern)
            if (-not $m.Success) { Step "  no current download link on $($Source.page)"; return $false }
            $url = $m.Value
        }
        Step "  downloading $url"
        $file = Join-Path $Work ([IO.Path]::GetFileName(([uri]$url).AbsolutePath))
        Get-File $url $file $Source.referer
        if (-not (Test-Signed $file $Source.signer)) { return $false }
        return (Invoke-Installer $file $Source.args)
    }
    catch { Step "  download failed: $($_.Exception.Message)"; return $false }
}

# A Windows optional feature (e.g. NetFx3, whose files come from Windows Update).
function Enable-Feature([string]$Name) {
    try {
        $f = Get-WindowsOptionalFeature -Online -FeatureName $Name -ErrorAction Stop
        if ($f.State -eq 'Enabled') { Step "  Windows feature $Name already on"; return $true }
        Step "  turning on Windows feature $Name"
        Enable-WindowsOptionalFeature -Online -FeatureName $Name -All -NoRestart -ErrorAction Stop | Out-Null
        return $true
    }
    catch { Step "  Windows feature $Name failed: $($_.Exception.Message)"; return $false }
}

# One wimguardium-software.json entry: its sources in order until one installs.
function Install-Tool($Tool) {
    Step "$($Tool.name)"
    foreach ($s in $Tool.sources) {
        $ok = if ($s.winget) { Install-Winget $s.winget -InstallerType $s.installerType }
              elseif ($s.store) { Step "  Microsoft Store product $($s.store)"; Install-StoreApp $s.store $s.signer }
              elseif ($s.feature) { Enable-Feature $s.feature }
              elseif ($s.page -or $s.url) { Install-FromWeb $s }
        if ($ok) { Step "  $($Tool.name) installed"; return $true }
    }
    Step "  $($Tool.name) could not be installed from any source"; return $false
}

# ---------------------------------------------------------------- runtimes
# .NET: every release channel from Microsoft's own release catalog, so new and retired
# versions are picked up without changes here. Supported = support phase active or
# maintenance; all = also out-of-support channels back to 3.1 (the first with a Windows
# Desktop runtime that current apps use). x64 Desktop and ASP.NET Core runtimes come from
# winget first; the catalog's own links (SHA-512 published) are the fallback, and the
# only source for the x86 Desktop runtime (32-bit apps).
function Get-DotNetFile($Release, [string]$Part, [string]$Rid) {
    $Release.$Part.files | Where-Object { $_.rid -eq $Rid -and $_.name -like '*.exe' } | Select-Object -First 1
}
function Install-DotNetFile($File, [string]$Label) {
    if (-not $File) { Step "  no $Label installer in Microsoft's catalog"; return $false }
    try {
        $path = Join-Path $Work $File.name
        Step "  $Label from Microsoft's .NET catalog"
        Get-File $File.url $path
        $h = (Get-FileHash -Path $path -Algorithm SHA512).Hash
        if ($h -ne $File.hash.ToUpper()) { Step "  $($File.name): SHA-512 does not match Microsoft's catalog; not installing"; return $false }
        if (-not (Test-Signed $path 'Microsoft Corporation')) { return $false }
        return (Invoke-Installer $path '/install /quiet /norestart')
    }
    catch { Step "  $Label download failed: $($_.Exception.Message)"; return $false }
}
function Install-DotNet([bool]$All) {
    try { $idx = Invoke-RestMethod -Uri 'https://builds.dotnet.microsoft.com/dotnet/release-metadata/releases-index.json' -TimeoutSec 60 -ErrorAction Stop }
    catch { Step ".NET: Microsoft's release catalog is not reachable ($($_.Exception.Message))"; return }
    $arm = $env:PROCESSOR_ARCHITECTURE -eq 'ARM64'
    $chans = @($idx.'releases-index' | Where-Object {
            $ph = $_.'support-phase'
            ($ph -in 'active', 'maintenance') -or ($All -and $ph -eq 'eol' -and [version]$_.'channel-version' -ge [version]'3.1')
        } | Sort-Object { [version]$_.'channel-version' })
    Step ".NET: $(($chans | ForEach-Object { "$($_.'channel-version') ($($_.'support-phase'))" }) -join ', ')"
    foreach ($c in $chans) {
        $v = $c.'channel-version'
        $suffix = if ($v -match '^(\d+)\.0$') { $Matches[1] } else { $v -replace '\.', '_' }   # 10.0 -> 10, 3.1 -> 3_1
        $rel = $null
        try {
            $cat = Invoke-RestMethod -Uri $c.'releases.json' -TimeoutSec 60 -ErrorAction Stop
            $rel = $cat.releases | Where-Object { $_.'release-version' -eq $cat.'latest-release' } | Select-Object -First 1
        }
        catch { Step "  .NET $($v): release details not reachable ($($_.Exception.Message))" }
        $native = if ($arm) { 'win-arm64' } else { 'win-x64' }
        Step ".NET $v Desktop Runtime ($native)"
        if (-not (Install-Winget "Microsoft.DotNet.DesktopRuntime.$suffix")) { [void](Install-DotNetFile (Get-DotNetFile $rel 'windowsdesktop' $native) ".NET $v Desktop Runtime") }
        Step ".NET $v Desktop Runtime (win-x86, for 32-bit apps)"
        if (-not (Install-Winget "Microsoft.DotNet.DesktopRuntime.$suffix" -Architecture x86 -Force)) { [void](Install-DotNetFile (Get-DotNetFile $rel 'windowsdesktop' 'win-x86') ".NET $v Desktop Runtime x86") }
        Step ".NET $v ASP.NET Core Runtime ($native)"
        if (-not (Install-Winget "Microsoft.DotNet.AspNetCore.$suffix")) { [void](Install-DotNetFile (Get-DotNetFile $rel 'aspnetcore-runtime' $native) ".NET $v ASP.NET Core Runtime") }
    }
}
# Java: an Eclipse Temurin JRE for every LTS release Adoptium currently ships (its API
# names them, so a new LTS is picked up on its own), oldest first. winget first; Adoptium's
# version-agnostic installer link is the fallback.
function Install-Java {
    try { $info = Invoke-RestMethod -Uri 'https://api.adoptium.net/v3/info/available_releases' -TimeoutSec 60 -ErrorAction Stop }
    catch { Step "Java: Adoptium's release list is not reachable ($($_.Exception.Message))"; return }
    $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'aarch64' } else { 'x64' }
    $lts = @($info.available_lts_releases | ForEach-Object { [int]$_ } | Sort-Object)
    Step "Java (Eclipse Temurin JRE): LTS releases $($lts -join ', ')"
    foreach ($n in $lts) {
        Step "Eclipse Temurin JRE $n"
        if (Install-Winget "EclipseAdoptium.Temurin.$n.JRE") { continue }
        try {
            $path = Join-Path $Work "temurin-$n-jre.msi"
            $url = "https://api.adoptium.net/v3/installer/latest/$n/ga/windows/$arch/jre/hotspot/normal/eclipse"
            Step "  downloading $url"
            Get-File $url $path
            if (Test-Signed $path 'Eclipse') { [void](Invoke-Installer 'msiexec.exe' "/i `"$path`" /qn /norestart") }
        }
        catch { Step "  Temurin JRE $n download failed: $($_.Exception.Message)" }
    }
    $env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $jv = cmd.exe /c 'java -version 2>&1' | Select-Object -First 1
    if ($jv) { Step "Java on the PATH: $jv" }
}
function Install-Runtimes([string]$Level) {
    $all = $Level -eq 'all'
    $arm = $env:PROCESSOR_ARCHITECTURE -eq 'ARM64'
    Step "Runtimes: $(if ($all) { 'supported and out-of-support' } else { 'supported only' })"
    # Fixed entries (Visual C++, .NET Framework 3.5, DirectX, VSTO) from wimguardium-software.json
    foreach ($t in @($tools.runtimes | Where-Object { ($all -or $_.level -ne 'all') -and ($arm -or -not $_.arm64) })) { [void](Install-Tool $t) }
    Install-DotNet $all
    Install-Java
}

# ---------------------------------------------------------------- your software
# Silent switches for an EXE installer, from the installer technology it was built with
# (its marker text in the first part of the file). $null: unknown, or it can't install for
# all users; the log says which, and a software.txt line can give the switches.
function Get-SilentSwitches([string]$File) {
    $fs = [IO.File]::OpenRead($File)
    try { $n = [Math]::Min($fs.Length, 32MB); $buf = New-Object byte[] $n; [void]$fs.Read($buf, 0, $n) } finally { $fs.Close() }
    $t = [Text.Encoding]::GetEncoding(28591).GetString($buf)   # Latin-1: one char per byte
    $kinds = @(
        @{ Name = 'WiX Burn bundle';    Mark = '.wixburn';            Switches = '/quiet /norestart' }
        @{ Name = 'Inno Setup';         Mark = 'Inno Setup';          Switches = '/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /SP- /ALLUSERS' }
        @{ Name = 'NSIS';               Mark = 'Nullsoft';            Switches = '/S' }
        @{ Name = 'Advanced Installer'; Mark = 'Advanced Installer';  Switches = '/exenoui /qn /norestart' }
        @{ Name = 'InstallShield';      Mark = 'InstallShield';       Switches = '/s /v"/qn /norestart"' }
        @{ Name = 'Squirrel';           Mark = 'SquirrelSetup';       Switches = $null; Why = 'installs for one user only' }
    )
    foreach ($k in $kinds) {
        if ($t.Contains($k.Mark)) {
            if ($k.Switches) { Step "  $($k.Name) installer: $($k.Switches)" } else { Step "  $($k.Name) installer, which $($k.Why); skipped" }
            return $k.Switches
        }
    }
    Step "  installer type not recognised; skipped. Add a line '$(Split-Path $File -Leaf) | <silent switches>' to software.txt"
    return $null
}
# A local installer file. $Signed: refuse files without a valid signature (downloads).
function Install-File([string]$Path, [string]$Switches, [bool]$Signed) {
    $name = Split-Path $Path -Leaf
    $ext = [IO.Path]::GetExtension($Path).ToLower()
    if ($ext -in '.exe', '.msi') {
        $sig = Get-AuthenticodeSignature -FilePath $Path
        if ($sig.Status -eq 'Valid') { Step "  signed by $($sig.SignerCertificate.GetNameInfo('SimpleName', $false))" }
        elseif ($Signed) { Step "  $name has no valid signature ($($sig.Status)); not installing a download that is unsigned. Download it yourself and drop it in the software folder to install it anyway"; return $false }
        else { Step "  warning: $name has no valid signature ($($sig.Status)); installing because you placed it in the software folder" }
    }
    switch ($ext) {
        '.msi' {
            $a = "/i `"$Path`" /qn /norestart ALLUSERS=1 /L*v `"$LogDir\msi-$([IO.Path]::GetFileNameWithoutExtension($Path)).log`""
            $mst = [IO.Path]::ChangeExtension($Path, '.mst')
            if (-not $Switches -and (Test-Path $mst)) { $a += " TRANSFORMS=`"$mst`"" }
            if ($Switches) { $a += " $Switches" }
            return (Invoke-Installer 'msiexec.exe' $a -OkCodes 1638)   # 1638: this or a newer version is installed
        }
        '.exe' {
            if (-not $Switches) { $Switches = Get-SilentSwitches $Path }
            if (-not $Switches) { return $false }
            return (Invoke-Installer $Path $Switches)
        }
        '.xml' { return (Install-Office $Path) }
        # Scripts (a vendor's install script, for example) run as written; its arguments follow "|".
        '.ps1' { return (Invoke-Installer "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe" "-NoProfile -ExecutionPolicy Bypass -File `"$Path`" $Switches".TrimEnd()) }
        { $_ -in '.bat', '.cmd' } { $c = "`"$Path`" $Switches".TrimEnd(); return (Invoke-Installer "$env:windir\System32\cmd.exe" "/d /c `"$c`"") }
        { $_ -in '.msix', '.msixbundle', '.appx', '.appxbundle' } {
            try {
                Step "  provisioning $name for all users"
                Add-AppxProvisionedPackage -Online -PackagePath $Path -SkipLicense -ErrorAction Stop | Out-Null
                return $true
            }
            catch { Step "  provisioning failed: $($_.Exception.Message)"; return $false }
        }
        default { Step "  $name is not an installer this stage runs (msi, exe, msix, appx, Office configuration xml, ps1, bat, cmd)"; return $false }
    }
}
# Microsoft 365 Apps / Office: a configuration file (Office Deployment Tool XML, from Microsoft's
# Office Customization Tool at config.office.com or written by hand), used unchanged by the
# Office Deployment Tool's setup.exe, downloaded every build from Microsoft's Office CDN
# (always the current one) and checked to be signed by Microsoft. The tool itself judges the
# file; when it fails, its exit code and logs are kept with the build log. Office comes from
# wherever the file says (by default Microsoft's CDN).
$OfficeSetupUrl = 'https://officecdn.microsoft.com/pr/wsus/setup.exe'
# An Office configuration file: its root element is <Configuration> (or, if it isn't valid XML,
# it contains one, so the tool reports the problem rather than the file being passed over).
function Test-OfficeXml([string]$Path) {
    try { $d = New-Object System.Xml.XmlDocument; $d.Load($Path); return ($d.DocumentElement.get_Name() -ceq 'Configuration') }
    catch { return ((Get-Content -LiteralPath $Path -Raw -ErrorAction SilentlyContinue) -match '<Configuration') }
}
function Install-Office([string]$Path) {
    $name = Split-Path $Path -Leaf
    if (-not (Test-OfficeXml $Path)) { Step "  $name is not an Office configuration file (root element <Configuration>)"; return $false }
    if (-not $online) { Step '  skipped: no internet connection'; return $false }
    $dir = Join-Path $Work 'office'
    New-Item -Path $dir -ItemType Directory -Force | Out-Null
    $setup = Join-Path $dir 'setup.exe'
    try { Get-File $OfficeSetupUrl $setup }
    catch { Step "  could not download the Office Deployment Tool: $($_.Exception.Message)"; return $false }
    if (-not (Test-Signed $setup '^CN=Microsoft Corporation,')) { return $false }
    Step "  Office Deployment Tool $((Get-Item $setup).VersionInfo.FileVersion), signed by Microsoft"
    $xml = Join-Path $dir $name
    Copy-Item -LiteralPath $Path -Destination $xml -Force
    $start = Get-Date
    $ok = Invoke-Installer $setup "/configure `"$xml`"" -Minutes 120
    $c2r = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Office\ClickToRun\Configuration' -ErrorAction SilentlyContinue
    if ($c2r -and $c2r.VersionToReport) { Step "  Office $($c2r.VersionToReport) ($($c2r.Platform)): $($c2r.ProductReleaseIds)" }
    elseif ($ok) { Step '  setup ended without an Office installation'; $ok = $false }
    if (-not $ok) {
        # The tool's own logs (it writes them to the SYSTEM account's temp folder) say why.
        $keep = Join-Path $LogDir 'Office'
        $logs = @(Get-ChildItem -Path "$env:SystemRoot\Temp" -Filter '*.log' -File -ErrorAction SilentlyContinue |
            Where-Object { $_.LastWriteTime -ge $start })
        if ($logs) {
            New-Item -Path $keep -ItemType Directory -Force | Out-Null
            $logs | Copy-Item -Destination $keep -Force -ErrorAction SilentlyContinue
            Step "  the Office Deployment Tool's logs are in $keep ($($logs.Count) file(s)); check the configuration file at config.office.com (Import)"
        }
        else { Step "  the Office Deployment Tool left no log; check the configuration file at config.office.com (Import)" }
    }
    return $ok
}
# A download link: saved under the name the server gives (or the link's), checked, installed.
function Install-Link([string]$Url, [string]$Switches) {
    try {
        $tmp = Join-Path $Work ('dl-' + [guid]::NewGuid().ToString('N'))
        $r = Invoke-WebRequest -Uri $Url -OutFile $tmp -PassThru -UseBasicParsing -TimeoutSec 1800 -Headers @{ 'User-Agent' = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' } -ErrorAction Stop
        $name = $null
        $cd = "$($r.Headers['Content-Disposition'])"
        if ($cd -match 'filename\*?=(?:UTF-8'''')?"?([^";]+)"?') { $name = [uri]::UnescapeDataString($Matches[1]) }
        if (-not $name) { $name = [IO.Path]::GetFileName($r.BaseResponse.ResponseUri.AbsolutePath) }
        $name = ($name -replace '[\\/:*?"<>|]', '_')
        if ([IO.Path]::GetExtension($name).ToLower() -notin '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle') {
            # No usable name: tell by content (MZ = exe, OLE = msi).
            $fs = [IO.File]::OpenRead($tmp); $b = New-Object byte[] 4; [void]$fs.Read($b, 0, 4); $fs.Close()
            $name = if ($b[0] -eq 0x4D -and $b[1] -eq 0x5A) { "download-$([IO.Path]::GetFileNameWithoutExtension($tmp)).exe" }
                    elseif ($b[0] -eq 0xD0 -and $b[1] -eq 0xCF -and $b[2] -eq 0x11 -and $b[3] -eq 0xE0) { "download-$([IO.Path]::GetFileNameWithoutExtension($tmp)).msi" }
            if (-not $name) { Step "  the download is not an installer this stage runs"; return $false }
        }
        $dir = Join-Path $Work ('dl-' + [guid]::NewGuid().ToString('N')); New-Item -Path $dir -ItemType Directory -Force | Out-Null
        $path = Join-Path $dir $name; Move-Item -Path $tmp -Destination $path -Force
        Step "  downloaded $name ($([Math]::Round((Get-Item $path).Length / 1MB, 1)) MB)"
        return (Install-File $path $Switches $true)
    }
    catch { Step "  download failed: $($_.Exception.Message)"; return $false }
}
# software.txt, top to bottom, then every installer in the folder the list did not name
# (in name order, so a 01-, 02- prefix sets the order).
function Install-YourSoftware {
    $list = Join-Path $SoftDir 'software.txt'
    $named = @{}; $active = 0
    $lines = if (Test-Path $list) { @(Get-Content -Path $list) } else { @() }
    foreach ($raw in $lines) {
        $line = ($raw -replace '(^|\s)#.*$', '').Trim()   # comments: whole lines, or after a space
        if (-not $line) { continue }
        $item = $line; $sw = $null
        $bar = $line.IndexOf('|')
        if ($bar -ge 0) { $item = $line.Substring(0, $bar).Trim(); $sw = $line.Substring($bar + 1).Trim() }
        $active++
        Step "Your software: $item"
        $ok = $false
        if ($item -match '^winget:(.+)$') { $ok = $online -and (Install-Winget $Matches[1].Trim() $sw) }
        elseif ($item -match '^store:(.+)$') { $ok = $online -and (Install-StoreApp $Matches[1].Trim() $null) }
        elseif ($item -match '^https?://') { $ok = $online -and (Install-Link $item $sw) }
        elseif ($item -match '^office:(.+)$') {
            $x = $Matches[1].Trim(); $named[$x.ToLower()] = $true
            $path = Join-Path $SoftDir $x
            if (Test-Path -LiteralPath $path -PathType Leaf) { $ok = Install-Office $path }
            else { Step "  $x is not in the software folder" }
        }
        else {
            $path = Join-Path $SoftDir $item
            $named[$item.ToLower()] = $true
            if (Test-Path -LiteralPath $path -PathType Leaf) { $ok = Install-File $path $sw $false }
            else { Step "  $item is not in the software folder" }
        }
        if (-not $online -and $item -match '^(winget:|store:|https?://)') { Step '  skipped: no internet connection' }
        Step "  $(if ($ok) { 'done' } else { 'not installed' })"
    }
    $files = @(Get-ChildItem -Path $SoftDir -File -ErrorAction SilentlyContinue |
        Where-Object { ($_.Extension -in '.exe', '.msi', '.msix', '.msixbundle', '.appx', '.appxbundle', '.ps1', '.bat', '.cmd' -or ($_.Extension -eq '.xml' -and (Test-OfficeXml $_.FullName))) -and -not $named[$_.Name.ToLower()] } |
        Sort-Object Name)
    foreach ($f in $files) {
        Step "Your software: $($f.Name)"
        $ok = Install-File $f.FullName $null $false
        Step "  $(if ($ok) { 'done' } else { 'not installed' })"
    }
    if (-not $active -and -not $files) { Step 'Your software: nothing in software.txt or the software folder' }
}

# Provisioning packages: applied as at runtime, without prompts, each with its own log next to
# the build log. The Entra enrollment package goes first and the join is confirmed before the
# rest (an RMM's package, for example) hands the device on. Each file is deleted once applied:
# packages carry an enrollment token or an install key.
$EnrollPackage = 'entra-enrollment.ppkg'
function Test-EntraJoined { [bool]((dsregcmd.exe /status) -match '^\s*AzureAdJoined\s*:\s*YES') }
function Install-ProvisioningPackages {
    $pkgs = @(Get-ChildItem -Path $ProvDir -Filter '*.ppkg' -File -ErrorAction SilentlyContinue |
        Sort-Object @{ Expression = { $_.Name -ne $EnrollPackage } }, Name)
    if (-not $pkgs) { Step 'Provisioning packages: none'; return }
    foreach ($p in $pkgs) {
        $enroll = $p.Name -eq $EnrollPackage
        Step "Provisioning package: $($p.Name)"
        if ($enroll -and (Test-EntraJoined)) { Step '  already joined to Entra ID; not applied' }
        else {
            $plog = Join-Path $LogDir "ppkg-$($p.BaseName)"
            try {
                Install-ProvisioningPackage -PackagePath $p.FullName -ForceInstall -QuietInstall -LogsDirectoryPath $plog -ErrorAction Stop | Out-Null
                Step '  applied'
                if ($enroll) {
                    $until = (Get-Date).AddMinutes(5)
                    while (-not (Test-EntraJoined) -and (Get-Date) -lt $until) { Start-Sleep -Seconds 10 }
                    if (Test-EntraJoined) { Step '  joined to Entra ID (Intune enrollment follows)' }
                    else { Step "  not joined to Entra ID after 5 minutes; see dsregcmd /status and $plog" }
                }
            }
            catch { Step "  applying failed: $($_.Exception.Message) (logs: $plog)" }
        }
        Remove-Item -LiteralPath $p.FullName -Force -ErrorAction SilentlyContinue
    }
    Remove-Item -LiteralPath $ProvDir -Recurse -Force -ErrorAction SilentlyContinue
}

# ---------------------------------------------------------------- device facts
$cs    = Get-CimInstance -ClassName Win32_ComputerSystem
$csp   = Get-CimInstance -ClassName Win32_ComputerSystemProduct
$board = Get-CimInstance -ClassName Win32_BaseBoard
$chassisTypes = @((Get-CimInstance -ClassName Win32_SystemEnclosure).ChassisTypes)
$isLaptop = [bool]($chassisTypes | Where-Object { $_ -in 8, 9, 10, 11, 12, 14, 18, 21, 30, 31, 32 })
$Make = $cs.Manufacturer
# -Include arrives as one comma-separated string when run with -File.
$Include = @($Include | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
function Test-Match($m) {
    if (-not $m) { return $true }
    if ($m.manufacturer -and $cs.Manufacturer -notmatch $m.manufacturer) { return $false }
    if ($m.model -and $cs.Model -notmatch $m.model) { return $false }
    if ($m.version -and $csp.Version -notmatch $m.version) { return $false }
    if ($m.board -and $board.Manufacturer -notmatch $m.board) { return $false }
    if ($m.chassis -eq 'laptop' -and -not $isLaptop) { return $false }
    if ($m.chassis -eq 'desktop' -and $isLaptop) { return $false }
    if ($m.pci) {
        $dev = @(Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.InstanceId -match "^PCI\\$($m.pci)" -and (-not $m.pciClass -or $_.Class -match $m.pciClass) })
        if (-not $dev) { return $false }
    }
    return $true
}

Step 'Software stage (WIMguardium)'
Step "Device: $Make | $($cs.Model) | $($csp.Version) | board $($board.Manufacturer) $($board.Product) | $(if ($isLaptop) { 'laptop' } else { 'desktop' })"
$wpbt = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name DisableWpbtExecution -ErrorAction SilentlyContinue).DisableWpbtExecution
Step "Software installs from firmware (WPBT): $(if ($wpbt -eq 1) { 'blocked' } else { 'allowed' })"
Step "Settings: Windows Update OEM=$Oem$(if ($Chip) { ' chip vendors' }) runtimes=$Runtimes$(if ($Software) { ' your software' })$(if ($Include) { " include=$($Include -join ',')" })"

$tools = $null
try { $tools = Get-Content -Path (Join-Path $PSScriptRoot 'wimguardium-software.json') -Raw -ErrorAction Stop | ConvertFrom-Json }
catch { Step "Tool list wimguardium-software.json not readable ($($_.Exception.Message)); consumer and chip tools and fixed runtimes are skipped" }

# ---- network (wait up to 5 minutes). Without it only installers already in the software
# folder can run; Windows Update installs drivers later.
$online = $false
for ($i = 0; $i -lt 60; $i++) {
    try { Invoke-WebRequest -Uri 'https://www.powershellgallery.com/' -UseBasicParsing -Method Head -TimeoutSec 10 | Out-Null; $online = $true; break }
    catch { Start-Sleep -Seconds 5 }
}
if (-not $online) {
    Step 'No internet connection: drivers, runtimes and downloads are skipped'
    if ($Software) { Install-YourSoftware }
    if ($Provisioning) { Install-ProvisioningPackages }
    Done
}

# ---- PowerShell Gallery access, then the OSD module (latest release)
try {
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
        Invoke-Gallery 'NuGet provider' { Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers -ErrorAction Stop }
    }
}
catch { Step "NuGet provider: $($_.Exception.Message)" }
$osd = $false
Step 'Driver work by the OSD module (OSDCloud), David Segura / Recast Software, GPL-3.0: https://github.com/OSDeploy/OSD'
try {
    Invoke-Gallery 'OSD module' { Install-Module -Name OSD -Force -Scope AllUsers -AllowClobber -SkipPublisherCheck -ErrorAction Stop }
    Import-Module -Name OSD -Force -ErrorAction Stop
    Step "OSD module $((Get-Module OSD).Version) loaded"; $osd = $true
}
catch { Step "Could not install the OSD module ($($_.Exception.Message)); its steps are skipped" }

# ---- 1. Windows Update: the baseline the vendor tools build on
if ($osd) {
    try { Step 'Windows Update: searching for drivers'; Start-WindowsUpdateDriver | Out-Host }
    catch { Step "Windows Update driver step failed: $($_.Exception.Message)" }
}

# ---- 2. OEM business tools (each vendor's own support check first)
$businessTool = $false     # a business update tool supports this model
if ($Oem -ne 'none') {
    $updated = $false      # drivers came from a vendor tool or catalog
    try {
        switch -Regex ($Make) {
            '^(Dell|Alienware)' {
                if ($osd -and (Test-DCUSupport)) {
                    $businessTool = $true
                    Step 'Dell: Dell Command Update supports this model'
                    if ((Install-Winget 'Dell.CommandUpdate.Universal') -or (Install-Winget 'Dell.CommandUpdate')) {
                        $dcu = Get-ChildItem -Path "$env:ProgramFiles\Dell\CommandUpdate\dcu-cli.exe", "${env:ProgramFiles(x86)}\Dell\CommandUpdate\dcu-cli.exe" -ErrorAction SilentlyContinue | Select-Object -First 1
                        if ($dcu) {
                            & $dcu.FullName /configure -userConsent=disable -silent | Out-Null   # no usage data to Dell
                            Step 'Dell Command Update: drivers, BIOS, firmware (no restart)'
                            $p = Start-Process -FilePath $dcu.FullName -ArgumentList '/applyUpdates', '-reboot=disable', '-silent', "-outputLog=$LogDir\DellCommandUpdate.log" -Wait -PassThru
                            $why = @{ 0 = 'done'; 1 = 'done, restart needed'; 5 = 'restart pending from an earlier step'; 7 = 'model not supported'; 500 = 'no updates needed' }[$p.ExitCode]
                            Step "Dell Command Update exit code $($p.ExitCode)$(if ($why) { " ($why)" }); log $LogDir\DellCommandUpdate.log"
                            $updated = $true
                        }
                    }
                }
                elseif ($osd) { Step 'Dell: Dell Command Update does not support this model' }
            }
            '^(HP|Hewlett)' {
                if ($osd -and (Test-HPIASupport)) {
                    $businessTool = $true
                    Step 'HP: running HP Image Assistant (drivers, BIOS, firmware)'
                    Invoke-HPIA -Operation Analyze -Category Drivers, BIOS, Firmware -Selection All -Action Install -SilentMode -NoninteractiveMode
                    $updated = $true
                }
                elseif ($osd) { Step 'HP: HP Image Assistant does not support this model' }
            }
            '^LENOVO' {
                # Lenovo publishes a per-model update catalog (consumer models too); LSUClient
                # installs from it unattended, BIOS included, and skips anything that would prompt.
                $mt = if ($cs.Model.Length -ge 4) { $cs.Model.Substring(0, 4) }
                $cat = $false
                foreach ($osTag in 'Win11', 'Win10') {
                    try { Invoke-WebRequest -Uri "https://download.lenovo.com/catalog/$($mt)_$osTag.xml" -Method Head -UseBasicParsing -TimeoutSec 30 -ErrorAction Stop | Out-Null; $cat = $true; break } catch { }
                }
                if ($cat) {
                    Step "Lenovo: update catalog found for machine type $mt; updates by LSUClient (jantari, MIT): https://github.com/jantari/LSUClient"
                    try {
                        Invoke-Gallery 'LSUClient module' { Install-Module -Name LSUClient -Force -Scope AllUsers -SkipPublisherCheck -ErrorAction Stop }
                        Import-Module -Name LSUClient -Force -ErrorAction Stop
                        $pkgDir = Join-Path $Work 'lenovo'
                        $u = @(Get-LSUpdate | Where-Object { $_.Installer.Unattended })
                        Step "LSUClient: $($u.Count) unattended update(s) apply: $(($u | ForEach-Object Title) -join '; ')"
                        if ($u) {
                            $u | Save-LSUpdate -Path $pkgDir
                            $u | Install-LSUpdate -Path $pkgDir | Format-Table -AutoSize Title, Success, PendingAction | Out-Host
                        }
                        $updated = $true
                    }
                    catch { Step "LSUClient failed: $($_.Exception.Message)" }
                    if ($csp.Version -match '^Think') {
                        $businessTool = $true
                        Step 'Lenovo: installing Lenovo System Update for later updates'
                        [void](Install-Winget 'Lenovo.SystemUpdate')
                    }
                }
                else { Step "Lenovo: no update catalog for machine type $mt" }
            }
        }
    }
    catch { Step "OEM business tool step failed: $($_.Exception.Message)" }

    # No vendor tool updated the device: the model's OEM driver pack (OSD's catalogs cover
    # these makes only, and indexing them takes minutes, so other makes skip the lookup).
    if (-not $updated -and $osd -and $Make -match '^(Dell|HP|Hewlett|LENOVO|Microsoft|Panasonic)') {
        try {
            $pack = Get-OSDCloudDriverPack
            if ($pack) {
                Step "OEM driver pack: $($pack.Name)"
                $dir = 'C:\Drivers'
                Save-MyDriverPack -DownloadPath $dir -Expand
                Step 'Installing drivers from the pack'
                pnputil.exe /add-driver "$dir\*.inf" /subdirs /install | Out-Host
                Remove-Item -Path $dir -Recurse -Force -ErrorAction SilentlyContinue
            }
            else { Step 'No OEM driver pack for this model' }
        }
        catch { Step "OEM driver pack step failed: $($_.Exception.Message)" }
    }
}

# ---- 3. consumer tool, only where no business tool supports the model
if ($tools -and $Oem -eq 'all') {
    if ($businessTool) { Step 'Consumer tools: not needed (a business tool supports this model)' }
    else {
        $hit = @($tools.consumer | Where-Object { Test-Match $_.match } | Select-Object -First 1)
        if ($hit) { [void](Install-Tool $hit[0]) } else { Step "Consumer tools: none listed for $Make" }
    }
}

# ---- 4. chip vendors' tools
if ($tools -and $Chip) {
    $hits = @($tools.chip | Where-Object { Test-Match $_.match })
    if ($hits) { foreach ($t in $hits) { [void](Install-Tool $t) } } else { Step 'Chip vendor tools: no matching hardware' }
}

# ---- named entries (testing)
foreach ($n in $Include) {
    $t = @($tools.consumer) + @($tools.chip) + @($tools.runtimes) | Where-Object { $_.name -eq $n } | Select-Object -First 1
    if ($t) { [void](Install-Tool $t) } else { Step "No wimguardium-software.json entry named '$n'" }
}

# ---- 5. runtimes, the foundation your software builds on
if ($Runtimes -ne 'none') { Install-Runtimes $Runtimes }

# ---- 6. your software
if ($Software) { Install-YourSoftware }

# ---- what is still without a working driver
$problems = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' }
if ($problems) {
    Step "Devices still without a working driver: $(@($problems).Count)"
    $problems | Format-Table -AutoSize Class, FriendlyName, Status, InstanceId | Out-Host
}
else { Step 'Every present device has a working driver' }

# ---- 7. your provisioning packages: the hand-off to your management tools, last
if ($Provisioning) { Install-ProvisioningPackages }
Done
