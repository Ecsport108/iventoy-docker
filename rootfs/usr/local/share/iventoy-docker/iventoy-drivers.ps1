<#
iventoy-drivers.ps1 -- driver stage for unattended Windows builds served by iventoy-docker.

Runs once, from the answer file's FirstLogon commands (iventoy-docker inserts the call
ahead of the answer file's own first-logon script, so it finishes before enrollment and
the final restart). It never fails the build and never restarts the machine: every step
logs and moves on.

  -WindowsUpdate   1. every applicable driver Windows Update offers (the baseline)
  -Oem business    2. the OEM's business update tool where the model supports it, run
                      unattended: Dell Command Update, HP Image Assistant, Lenovo updates
                      (LSUClient, plus Lenovo System Update on Think models); otherwise the
                      model's OEM driver pack if one exists
  -Oem all         3. as business, plus the OEM's consumer tool (iventoy-drivers.json) where
                      no business tool supports the model. Most consumer tools cannot run
                      updates unattended, so they are installed for the user to run.
  -Chip            4. the chip vendors' driver tools (Intel, NVIDIA, AMD; iventoy-drivers.json)
  -Include NAME    install these iventoy-drivers.json entries whatever the hardware (testing)

Built on other projects, downloaded at run time and not part of this one:
  OSD module (OSDCloud), David Segura / Recast Software, GPL-3.0  https://github.com/OSDeploy/OSD
  LSUClient, jantari, MIT                                         https://github.com/jantari/LSUClient
  Get-MSStoreInstaller (Store download links), HJA, MIT           https://www.powershellgallery.com/packages/Get-MSStoreInstaller
Support checks follow OEMScout (consigcody94, MIT, https://github.com/consigcody94/OEMScout).

Log: C:\ProgramData\Build\Drivers.log
#>
[CmdletBinding()]
param(
    [switch]$WindowsUpdate,
    [ValidateSet('', 'business', 'all')][string]$Oem = '',
    [switch]$Chip,
    [string[]]$Include = @()
)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$LogDir = 'C:\ProgramData\Build'
$Work = Join-Path $env:windir 'Temp\iventoy-drivers'
New-Item -Path $LogDir, $Work -ItemType Directory -Force | Out-Null
Start-Transcript -Path (Join-Path $LogDir 'Drivers.log') -Append | Out-Null
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

function Step([string]$Message) { Write-Host "[$(Get-Date -Format HH:mm:ss)] $Message" -ForegroundColor Cyan }
function Done {
    Remove-Item -Path $Work -Recurse -Force -ErrorAction SilentlyContinue
    Step 'Driver stage finished.'; Stop-Transcript | Out-Null; exit 0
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
# Authenticode: valid, and (when given) signed by the expected publisher.
function Test-Signed([string]$File, [string]$Signer) {
    $s = Get-AuthenticodeSignature -FilePath $File
    if ($s.Status -ne 'Valid') { Step "  signature of $(Split-Path $File -Leaf): $($s.Status)"; return $false }
    if ($Signer -and $s.SignerCertificate.Subject -notmatch $Signer) { Step "  $(Split-Path $File -Leaf) is signed by $($s.SignerCertificate.Subject), expected $Signer"; return $false }
    return $true
}
function Invoke-Installer([string]$File, [string]$Arguments) {
    Step "  running $(Split-Path $File -Leaf) $Arguments"
    $p = Start-Process -FilePath $File -ArgumentList $Arguments -Wait -PassThru
    $ok = $p.ExitCode -in 0, 3010, 1641
    Step "  exit code $($p.ExitCode)$(if ($p.ExitCode -in 3010, 1641) { ' (restart needed; it happens at the end of the build)' })"
    return $ok
}

# ---------------------------------------------------------------- winget
$script:Winget = $null
function Get-Winget {
    if ($script:Winget) { return $script:Winget }
    $family = 'Microsoft.DesktopAppInstaller_8wekyb3d8bbwe'
    # On a fresh install the Store registers App Installer some time after the first
    # sign-in; register it now (Microsoft's documented fix) and wait briefly.
    for ($i = 0; $i -lt 12; $i++) {
        $pkg = Get-AppxPackage -Name Microsoft.DesktopAppInstaller -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
        $exe = if ($pkg) { Join-Path $pkg.InstallLocation 'winget.exe' }
        if ($exe -and (Test-Path $exe)) { $script:Winget = $exe; break }
        if ($i -eq 0) { try { Add-AppxPackage -RegisterByFamilyName -MainPackage $family -ErrorAction Stop } catch { } }
        Start-Sleep -Seconds 10
    }
    if ($script:Winget) { Step "winget $(& $script:Winget --version)" } else { Step 'winget is not available on this device' }
    return $script:Winget
}
function Install-Winget([string]$Id) {
    $wg = Get-Winget; if (-not $wg) { return $false }
    $common = @('install', '--id', $Id, '--exact', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity')
    Step "  winget install $Id (all users)"
    # Keep winget's messages in the log, without its spinner and progress bars.
    # Progress-bar block characters, and the same when misread as code page 437.
    $bars = '[{0}{1}]|{2}{3}' -f [char]0x2588, [char]0x2592, [char]0x393, [char]0xFB
    $quiet = { process { $l = "$_".Trim(); if ($l -and $l -notmatch '^[-\\|/]$' -and $l -notmatch $bars) { $l } } }
    [Console]::OutputEncoding = [Text.Encoding]::UTF8
    & $wg @common --scope machine 2>&1 | & $quiet | Out-Host; $code = $LASTEXITCODE
    # The package declares no machine-scope installer: retry with the package's default.
    if ($code -eq -1978335216) { Step '  no machine-scope installer declared; using the package default'; & $wg @common 2>&1 | & $quiet | Out-Host; $code = $LASTEXITCODE }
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
    $local = @()
    foreach ($f in $files) {
        $path = Join-Path $Work $f.FileName
        $got = $false
        # Each file has two links: the package itself and a small metadata cabinet. App
        # packages are zip files, so keep only a download that starts with "PK".
        foreach ($u in $f.Urls) {
            try {
                Get-File $u $path
                $fs = [IO.File]::OpenRead($path); $b = New-Object byte[] 2; [void]$fs.Read($b, 0, 2); $fs.Close()
                if ($b[0] -eq 0x50 -and $b[1] -eq 0x4B) { $got = $true; break }
            } catch { }
        }
        if (-not $got) { Step "  could not download $($f.FileName)"; return $false }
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
            Save-Script -Name Get-MSStoreInstaller -Path $Work -Repository PSGallery -Force -ErrorAction Stop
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

# One iventoy-drivers.json entry: its sources in order until one installs.
function Install-Tool($Tool) {
    Step "$($Tool.name)"
    foreach ($s in $Tool.sources) {
        $ok = if ($s.winget) { Install-Winget $s.winget }
              elseif ($s.store) { Step "  Microsoft Store product $($s.store)"; Install-StoreApp $s.store $s.signer }
              elseif ($s.page -or $s.url) { Install-FromWeb $s }
        if ($ok) { Step "  $($Tool.name) installed"; return $true }
    }
    Step "  $($Tool.name) could not be installed from any source"; return $false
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

Step 'Driver stage (iventoy-docker)'
Step "Device: $Make | $($cs.Model) | $($csp.Version) | board $($board.Manufacturer) $($board.Product) | $(if ($isLaptop) { 'laptop' } else { 'desktop' })"
$wpbt = (Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -Name DisableWpbtExecution -ErrorAction SilentlyContinue).DisableWpbtExecution
Step "Software installs from firmware (WPBT): $(if ($wpbt -eq 1) { 'blocked' } else { 'allowed' })"
Step "Settings:$(if ($WindowsUpdate) { ' Windows Update' })$(if ($Oem) { " OEM=$Oem" })$(if ($Chip) { ' chip vendors' })$(if ($Include) { " include=$($Include -join ',')" })"

$tools = $null
try { $tools = Get-Content -Path (Join-Path $PSScriptRoot 'iventoy-drivers.json') -Raw -ErrorAction Stop | ConvertFrom-Json }
catch { Step "Tool list iventoy-drivers.json not readable ($($_.Exception.Message)); consumer and chip tools are skipped" }

# ---- network (wait up to 5 minutes)
$online = $false
for ($i = 0; $i -lt 60; $i++) {
    try { Invoke-WebRequest -Uri 'https://www.powershellgallery.com/' -UseBasicParsing -Method Head -TimeoutSec 10 | Out-Null; $online = $true; break }
    catch { Start-Sleep -Seconds 5 }
}
if (-not $online) { Step 'No internet connection; skipping. Windows Update installs drivers later.'; Done }

# ---- PowerShell Gallery access, then the OSD module (latest release)
try {
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers | Out-Null
    }
}
catch { Step "NuGet provider: $($_.Exception.Message)" }
$osd = $false
if ($WindowsUpdate -or $Oem) {
    Step 'Driver work by the OSD module (OSDCloud), David Segura / Recast Software, GPL-3.0: https://github.com/OSDeploy/OSD'
    try {
        Install-Module -Name OSD -Force -Scope AllUsers -AllowClobber -SkipPublisherCheck -ErrorAction Stop
        Import-Module -Name OSD -Force -ErrorAction Stop
        Step "OSD module $((Get-Module OSD).Version) loaded"; $osd = $true
    }
    catch { Step "Could not install the OSD module ($($_.Exception.Message)); its steps are skipped" }
}

# ---- 1. Windows Update: the baseline the vendor tools build on
if ($WindowsUpdate -and $osd) {
    try { Step 'Windows Update: searching for drivers'; Start-WindowsUpdateDriver | Out-Host }
    catch { Step "Windows Update driver step failed: $($_.Exception.Message)" }
}

# ---- 2. OEM business tools (each vendor's own support check first)
$businessTool = $false     # a business update tool supports this model
if ($Oem) {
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
                        Install-Module -Name LSUClient -Force -Scope AllUsers -SkipPublisherCheck -ErrorAction Stop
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
    $t = @($tools.consumer) + @($tools.chip) | Where-Object { $_.name -eq $n } | Select-Object -First 1
    if ($t) { [void](Install-Tool $t) } else { Step "No iventoy-drivers.json entry named '$n'" }
}

# ---- what is still without a working driver
$problems = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' }
if ($problems) {
    Step "Devices still without a working driver: $(@($problems).Count)"
    $problems | Format-Table -AutoSize Class, FriendlyName, Status, InstanceId | Out-Host
}
else { Step 'Every present device has a working driver' }
Done
