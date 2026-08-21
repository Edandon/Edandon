# Restore KFMon after a Kobo firmware update (OCP post-update fix).
# Requires PowerShell 5+. If scripts are blocked:
#   Set-ExecutionPolicy -ExecutionPolicy RemoteSigned -Scope CurrentUser
[CmdletBinding()]
param(
    [switch]$Help,
    [switch]$DryRun,
    [switch]$Check,
    [string]$Mount,
    [string]$Package,
    [string]$IndexUrl = "https://storage.gra.cloud.ovh.net/v1/AUTH_2ac4bfee353948ec8ea7fd1710574097/kfmon-pub/kfmon.html",
    [string]$CacheDir = $(Join-Path $HOME ".cache\kobo-ocp"),
    [switch]$NoNickelMenuDirect,
    [switch]$NickelMenu
)

$ErrorActionPreference = "Stop"
$ScriptName = Split-Path -Leaf $PSCommandPath
$ExcludeLine = 'ExcludeSyncFolders=(calibre|\\.(?!kobo|adobe|calibre).+|([^.][^/]*/)+\\..+)'
$NickelMenuLine = 'menu_item:main:KOReader (direct):cmd_spawn:quiet:exec /mnt/onboard/.adds/koreader/koreader.sh'
$NickelMenuUrl = "https://github.com/pgaskin/NickelMenu/releases/latest/download/KoboRoot.tgz"

function Show-Help {
    @"
Restore KFMon after a Kobo firmware update.

A stock Kobo firmware update overwrites the startup script KFMon patches, so
the One-Click Package icon (and any NickelMenu entries that call KFMon) stop
launching KOReader. KOReader itself is usually still on the device. This
script reinstalls the small OCP-KFMon package, restores Nickel's hidden-folder
excludes, and writes a NickelMenu launcher that does not depend on KFMon.

Usage:
  $ScriptName [options]

Options:
  -Help                   Show this help
  -DryRun                 Print the plan; write nothing
  -Check                  Report device state; write nothing
  -Mount PATH             Use PATH instead of auto-detecting KOBOeReader
  -Package PATH           Use a local OCP-KFMon-*.zip instead of downloading
  -IndexUrl URL           Package index (default: NiLuJe kfmon-pub listing)
  -CacheDir PATH          Where to store downloaded zips
  -NoNickelMenuDirect     Do not write the durable NickelMenu launcher
  -NickelMenu             Reinstall NickelMenu (use after it vanishes from the Kobo menu)

Examples:
  $ScriptName
  $ScriptName -DryRun
  $ScriptName -Check
  $ScriptName -NickelMenu
  $ScriptName -Mount E:\
  $ScriptName -Package `$HOME\Downloads\OCP-KFMon-1.4.6-191-gca31869.zip
"@
}

function Fail {
    param([int]$Code, [string]$Message)
    Write-Host "Error: $Message" -ForegroundColor Red
    if ($Code -eq 2) {
        Write-Host "  $ScriptName -Mount E:\"
        Write-Host "  Plug the Kobo in, unlock it, and wait until the computer mounts KOBOeReader."
    }
    exit $Code
}

function Get-KoboMount {
    if ($Mount) { return $Mount }
    $vol = Get-Disk | Where-Object BusType -eq USB | Get-Partition | Get-Volume | Where-Object FileSystemLabel -eq 'KOBOeReader'
    if ($null -eq $vol) { return $null }
    return ($vol.DriveLetter + ":\")
}

function Get-OcpKfmon {
    param([string]$Html)
    if ($Html -notmatch 'href="([^"]*OCP-KFMon[^"]*\.zip)"') {
        Fail 1 "Could not find OCP-KFMon-*.zip in $IndexUrl"
    }
    $url = $Matches[1]
    $name = Split-Path -Leaf $url
    $md5 = $null
    if ($Html -match 'OCP-KFMon[^<]*</a></td>.*<td class="c">([0-9a-fA-F]{32})') {
        $md5 = $Matches[1]
    }
    return @{ Url = $url; Name = $name; Md5 = $md5 }
}

function Ensure-Excludes {
    param([string]$Conf)
    $dir = Split-Path -Parent $Conf
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    if (-not (Test-Path $Conf)) { New-Item -ItemType File -Path $Conf | Out-Null }
    $text = Get-Content -Raw -LiteralPath $Conf
    if ($text -like "*$ExcludeLine*") { return }
    $lines = Get-Content -LiteralPath $Conf
    $replaced = $false
    $out = foreach ($line in $lines) {
        if ($line -match '^ExcludeSyncFolders=') {
            $replaced = $true
            $ExcludeLine
        } else {
            $line
        }
    }
    if ($replaced) {
        Set-Content -LiteralPath $Conf -Value $out
    } else {
        Add-Content -LiteralPath $Conf -Value "`r`n[FeatureSettings]`r`n$ExcludeLine"
    }
}

if ($Help) {
    Show-Help
    exit 0
}

if ($PSVersionTable.PSVersion.Major -lt 5) {
    Fail 1 "This script requires PowerShell 5+."
}

$kobo = Get-KoboMount
if (-not $kobo) {
    Fail 2 "Couldn't find a Kobo eReader volume. Is one actually mounted?"
}
if (-not (Test-Path (Join-Path $kobo ".kobo"))) {
    Fail 2 "Can't find a .kobo directory; $kobo doesn't appear to be a Kobo eReader."
}

$conf = Join-Path $kobo ".kobo\Kobo\Kobo eReader.conf"
$nmFile = Join-Path $kobo ".adds\nm\koreader-direct"
$nmUninstall = Join-Path $kobo ".adds\nm\uninstall"

if ($Check) {
    $kr = if (Test-Path (Join-Path $kobo ".adds\koreader\koreader.sh")) { "yes" } else { "no" }
    $ex = "no"
    if (Test-Path $conf) {
        if (Select-String -LiteralPath $conf -Pattern '^ExcludeSyncFolders=' -Quiet) { $ex = "yes" }
    }
    $nm = if (Test-Path $nmFile) { "yes" } else { "no" }
    $png = if (Test-Path (Join-Path $kobo "kfmon.png")) { "yes" } else { "no" }
    $root = if (Test-Path (Join-Path $kobo ".kobo\KoboRoot.tgz")) { "yes" } else { "no" }
    Write-Output "mount: $kobo"
    Write-Output "KOReader: $kr"
    Write-Output "ExcludeSyncFolders: $ex"
    Write-Output "NickelMenu direct launcher: $nm"
    Write-Output "KFMon icon: $png"
    Write-Output "Staged KoboRoot.tgz: $root"
    exit 0
}

if ($NickelMenu) {
    $nmPkgName = "NickelMenu-KoboRoot.tgz"
    $nmPkgUrl = $NickelMenuUrl
    if ($Package) {
        if (-not (Test-Path -LiteralPath $Package)) {
            Fail 1 "Package not found: $Package`n  $ScriptName -NickelMenu -Package C:\path\KoboRoot.tgz"
        }
        $nmPkgName = Split-Path -Leaf $Package
        $nmPkgUrl = $Package
    }
    if ($DryRun) {
        Write-Output "dry-run: no files will be written"
        Write-Output "mount: $kobo"
        Write-Output "package: $nmPkgName (NickelMenu)"
        Write-Output "package_url: $nmPkgUrl"
        Write-Output "would_write: $(Join-Path $kobo '.kobo\KoboRoot.tgz')"
        Write-Output "would_remove: $nmUninstall"
        if (-not $NoNickelMenuDirect) {
            Write-Output "would_write: $nmFile"
        }
        Write-Output "next: eject and unplug; wait for the NickelMenu install reboot"
        exit 0
    }
    if (-not $Package) {
        New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
        $Package = Join-Path $CacheDir $nmPkgName
        Write-Output "downloading $nmPkgUrl"
        Invoke-WebRequest -UseBasicParsing -Uri $nmPkgUrl -OutFile $Package
    }
    Write-Output "preventing Nickel from scanning hidden directories"
    Ensure-Excludes -Conf $conf
    if (Test-Path -LiteralPath $nmUninstall) {
        Write-Output "removing NickelMenu uninstall marker"
        Remove-Item -LiteralPath $nmUninstall -Force
    }
    if (-not $NoNickelMenuDirect) {
        Write-Output "writing durable NickelMenu launcher (survives the next firmware update)"
        $nmDir = Split-Path -Parent $nmFile
        if (-not (Test-Path $nmDir)) { New-Item -ItemType Directory -Path $nmDir | Out-Null }
        Set-Content -LiteralPath $nmFile -Value $NickelMenuLine -NoNewline
        Add-Content -LiteralPath $nmFile -Value ""
    }
    $koboRoot = Join-Path $kobo ".kobo\KoboRoot.tgz"
    Write-Output "installing NickelMenu"
    Copy-Item -Force -LiteralPath $Package -Destination $koboRoot
    Write-Output "restored: NickelMenu ($nmPkgName)"
    Write-Output "mount: $kobo"
    Write-Output "kobo_root: $koboRoot"
    Write-Output "nickelmenu: $nmFile"
    Write-Output "next: eject and unplug the Kobo; wait for it to install the update and reboot"
    Write-Output "note: if Bluetooth is on in KOReader, leave via Reboot, not Exit, or NickelMenu can vanish again"
    exit 0
}

$ocpUrl = $null
$ocpName = $null
$ocpMd5 = $null
if ($Package) {
    if (-not (Test-Path -LiteralPath $Package)) {
        Fail 1 "Package not found: $Package`n  $ScriptName -Package C:\path\OCP-KFMon-*.zip"
    }
    $ocpName = Split-Path -Leaf $Package
} else {
    $html = (Invoke-WebRequest -UseBasicParsing -Uri $IndexUrl).Content
    $parsed = Get-OcpKfmon -Html $html
    $ocpUrl = $parsed.Url
    $ocpName = $parsed.Name
    $ocpMd5 = $parsed.Md5
}

if ($DryRun) {
    Write-Output "dry-run: no files will be written"
    Write-Output "mount: $kobo"
    Write-Output "package: $ocpName"
    Write-Output ("package_url: " + $(if ($ocpUrl) { $ocpUrl } else { $Package }))
    Write-Output "would_write: $conf (ExcludeSyncFolders=...)"
    Write-Output "would_unzip: $ocpName -> $kobo"
    Write-Output "would_verify: $(Join-Path $kobo '.kobo\KoboRoot.tgz') $(Join-Path $kobo 'kfmon.png')"
    if (-not $NoNickelMenuDirect) {
        Write-Output "would_write: $nmFile"
    }
    Write-Output "next: eject and unplug; wait for the KFMon install reboot"
    exit 0
}

if (-not $Package) {
    New-Item -ItemType Directory -Force -Path $CacheDir | Out-Null
    $Package = Join-Path $CacheDir $ocpName
    $needDl = $true
    if ((Test-Path $Package) -and $ocpMd5) {
        $got = (Get-FileHash -Algorithm MD5 -LiteralPath $Package).Hash.ToLower()
        if ($got -eq $ocpMd5.ToLower()) {
            $needDl = $false
            Write-Output "cache hit: $Package"
        }
    }
    if ($needDl) {
        Write-Output "downloading $ocpUrl"
        $tmp = "$Package.partial"
        Invoke-WebRequest -UseBasicParsing -Uri $ocpUrl -OutFile $tmp
        if ($ocpMd5) {
            $got = (Get-FileHash -Algorithm MD5 -LiteralPath $tmp).Hash.ToLower()
            if ($got -ne $ocpMd5.ToLower()) {
                Remove-Item -LiteralPath $tmp -Force
                Fail 1 "MD5 mismatch for $ocpName (got $got, want $ocpMd5)"
            }
        }
        Move-Item -Force -LiteralPath $tmp -Destination $Package
    }
}

Write-Output "preventing Nickel from scanning hidden directories"
Ensure-Excludes -Conf $conf

if (-not $NoNickelMenuDirect) {
    Write-Output "writing durable NickelMenu launcher (survives the next firmware update)"
    $nmDir = Split-Path -Parent $nmFile
    if (-not (Test-Path $nmDir)) { New-Item -ItemType Directory -Path $nmDir | Out-Null }
    Set-Content -LiteralPath $nmFile -Value $NickelMenuLine -NoNewline
    Add-Content -LiteralPath $nmFile -Value ""
}

Write-Output "installing $ocpName"
Expand-Archive -LiteralPath $Package -DestinationPath $kobo -Force

$koboRoot = Join-Path $kobo ".kobo\KoboRoot.tgz"
$kfmonPng = Join-Path $kobo "kfmon.png"
if (-not (Test-Path $koboRoot)) { Fail 1 "Unpacking was ineffective (no KoboRoot.tgz)." }
if (-not (Test-Path $kfmonPng)) { Fail 1 "Unpacking was ineffective (no kfmon.png)." }

Write-Output "restored: $ocpName"
Write-Output "mount: $kobo"
Write-Output "kobo_root: $koboRoot"
Write-Output "nickelmenu: $nmFile"
Write-Output "next: eject and unplug the Kobo; wait for it to install the update and reboot"
Write-Output "note: if KFMon still looks dead after that reboot, power-cycle once more"
exit 0
