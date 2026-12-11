<#
iventoy-drivers.ps1 -- driver stage for unattended Windows builds served by iventoy-docker.

Runs once, from the answer file's FirstLogon commands (iventoy-docker inserts the call
ahead of the answer file's own first-logon script, so it finishes before enrollment and
the final restart). It never fails the build: every step logs and moves on.

  -WindowsUpdate  install every applicable driver Windows Update offers (WINDOWS_UPDATE_DRIVERS)
  -Oem            OEM tooling (OEM_DRIVERS): the manufacturer's update utility where the
                  model supports one (Dell Command Update, HP Image Assistant, Lenovo
                  System Update), otherwise the model's OEM driver pack if one exists

The driver work itself is done by the OSD PowerShell module (OSDCloud) by David Segura /
Recast Software and its contributors, GPL-3.0: https://github.com/OSDeploy/OSD
It is downloaded from the PowerShell Gallery at run time (always the latest release) and
is not part of this project. This script only decides what to call.

Log: C:\ProgramData\Build\Drivers.log
#>
[CmdletBinding()]
param([switch]$WindowsUpdate, [switch]$Oem)

$ErrorActionPreference = 'Continue'
$ProgressPreference = 'SilentlyContinue'
$LogDir = 'C:\ProgramData\Build'
New-Item -Path $LogDir -ItemType Directory -Force | Out-Null
Start-Transcript -Path (Join-Path $LogDir 'Drivers.log') -Append | Out-Null

function Step([string]$Message) { Write-Host "[$(Get-Date -Format HH:mm:ss)] $Message" -ForegroundColor Cyan }
function Done { Step 'Driver stage finished.'; Stop-Transcript | Out-Null; exit 0 }

# Load one function from an OSD file without running the rest of that file (some OSD
# helper scripts execute code at load time). Found by name, so a moved file still works.
function Import-OsdFunction([string]$Name) {
    if (Get-Command $Name -ErrorAction SilentlyContinue) { return $true }
    $base = (Get-Module OSD).ModuleBase
    $hit = Get-ChildItem -Path $base -Recurse -Include *.ps1, *.psm1 -File -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -notlike '*.bak' } |
        Select-String -Pattern "^\s*function\s+$([regex]::Escape($Name))\b" -List | Select-Object -First 1
    if (-not $hit) { Step "OSD function $Name not found in this OSD release"; return $false }
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($hit.Path, [ref]$null, [ref]$null)
    $def = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name }, $true) | Select-Object -First 1
    if (-not $def) { return $false }
    # Define it in the global scope so the functions it calls can find each other.
    . ([scriptblock]::Create(($def.Extent.Text -replace '^\s*function\s+', 'function global:')))
    return $true
}

Step 'Driver stage (iventoy-docker)'
Step 'Driver work by the OSD module (OSDCloud), David Segura / Recast Software, GPL-3.0: https://github.com/OSDeploy/OSD'

# ---- network (wait up to 5 minutes)
$online = $false
for ($i = 0; $i -lt 60; $i++) {
    try { Invoke-WebRequest -Uri 'https://www.powershellgallery.com/' -UseBasicParsing -Method Head -TimeoutSec 10 | Out-Null; $online = $true; break }
    catch { Start-Sleep -Seconds 5 }
}
if (-not $online) { Step 'No internet connection; skipping. Windows Update installs drivers later.'; Done }

# ---- OSD module, latest release
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    if (-not (Get-PackageProvider -ListAvailable -Name NuGet -ErrorAction SilentlyContinue | Where-Object { $_.Version -ge [version]'2.8.5.201' })) {
        Install-PackageProvider -Name NuGet -MinimumVersion 2.8.5.201 -Force -Scope AllUsers | Out-Null
    }
    Install-Module -Name OSD -Force -Scope AllUsers -AllowClobber -SkipPublisherCheck -ErrorAction Stop
    Import-Module -Name OSD -Force -ErrorAction Stop
    Step "OSD module $((Get-Module OSD).Version) loaded"
}
catch { Step "Could not install the OSD module ($($_.Exception.Message)); skipping. Windows Update installs drivers later."; Done }

$cs  = Get-CimInstance -ClassName Win32_ComputerSystem
$csp = Get-CimInstance -ClassName Win32_ComputerSystemProduct
Step "Device: $($cs.Manufacturer) | $($cs.Model) | $($csp.Version)"

# ---- OEM tooling first (it brings the OEM-validated set plus BIOS/firmware); Windows
#      Update afterwards fills whatever is still missing.
if ($Oem) {
    $handled = $false
    try {
        switch -Regex ($cs.Manufacturer) {
            '^Dell' {
                if ((Import-OsdFunction 'osdcloud-InstallDCU') -and (Import-OsdFunction 'osdcloud-RunDCU')) {
                    Step 'Dell: installing Dell Command Update (only if Dell lists this model)'
                    osdcloud-InstallDCU
                    if (Test-Path 'C:\Program Files*\Dell\CommandUpdate\dcu-cli.exe') {
                        foreach ($type in 'driver', 'bios', 'firmware') { Step "Dell Command Update: $type"; osdcloud-RunDCU -UpdateType $type }
                        $handled = $true
                    }
                    else { Step 'Dell Command Update is not available for this model' }
                }
            }
            '^(HP|Hewlett)' {
                if ((Import-OsdFunction 'Test-HPIASupport') -and (Test-HPIASupport)) {
                    Step 'HP: running HP Image Assistant (drivers, BIOS, firmware)'
                    Invoke-HPIA -Operation Analyze -Category Drivers, BIOS, Firmware -Selection All -Action Install -SilentMode -NoninteractiveMode
                    $handled = $true
                }
                else { Step 'HP Image Assistant does not support this model' }
            }
            '^LENOVO' {
                if ($csp.Version -match '^Think') {
                    if (Import-OsdFunction 'Install-LenovoSystemUpdater') {
                        if (Import-OsdFunction 'Invoke-LenovoSystemUpdater') {
                            Step 'Lenovo: running Lenovo System Update (drivers, BIOS)'
                            Invoke-LenovoSystemUpdater
                            $handled = $true
                        }
                    }
                }
                else { Step 'Lenovo System Update supports Think models only' }
            }
        }
    }
    catch { Step "OEM utility step failed: $($_.Exception.Message)" }

    # OSD's driver-pack catalogs cover these makes only; indexing them takes minutes
    # (HP's alone about 4), so skip the lookup for anything else.
    if (-not $handled -and $cs.Manufacturer -notmatch '^(Dell|HP|Hewlett|LENOVO|Microsoft|Panasonic)') {
        Step 'No OEM utility or driver pack for this make; Windows Update covers it'
        $handled = $true
    }
    if (-not $handled) {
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
            else { Step 'No OEM utility or driver pack for this model; Windows Update covers it' }
        }
        catch { Step "OEM driver pack step failed: $($_.Exception.Message)" }
    }
}

# ---- Windows Update drivers
if ($WindowsUpdate) {
    try { Step 'Windows Update: searching for drivers'; Start-WindowsUpdateDriver | Out-Host }
    catch { Step "Windows Update driver step failed: $($_.Exception.Message)" }
}

# ---- what is still without a working driver
$problems = Get-PnpDevice -PresentOnly -ErrorAction SilentlyContinue | Where-Object { $_.Status -ne 'OK' }
if ($problems) {
    Step "Devices still without a working driver: $(@($problems).Count)"
    $problems | Format-Table -AutoSize Class, FriendlyName, Status, InstanceId | Out-Host
}
else { Step 'Every present device has a working driver' }
Done
