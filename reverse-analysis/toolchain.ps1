#requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$InstallMissing,
    [string[]]$CacheDirectory = @()
)

$ErrorActionPreference = 'Stop'
$tools = Join-Path (Split-Path $PSScriptRoot -Parent) '.toolchain'
$packages = @(
    @{
        Name = 'JADX'
        File = 'jadx-1.5.7-win.zip'
        Url = 'https://github.com/skylot/jadx/releases/download/v1.5.7/jadx-gui-1.5.7-with-jre-win.zip'
        Sha256 = 'feb4da024d3555b6f03cb03001352f87593b0b4f45e55ae4df939e558c6ffb63'
        Entry = 'jadx/lib/jadx-gui-1.5.7-all.jar'
        Extract = 'jadx'
    }
    @{
        Name = 'Apktool'
        File = 'apktool_3.0.3.jar'
        Url = 'https://github.com/iBotPeaches/Apktool/releases/download/v3.0.3/apktool_3.0.3.jar'
        Sha256 = 'dbf930b076c6b9be08d57c449cacefc3bdd6b71ebd59b3066fc0e1f5b14f9423'
        Entry = 'apktool_3.0.3.jar'
    }
    @{
        Name = 'Android Platform Tools'
        File = 'platform-tools.zip'
        Url = 'https://dl.google.com/android/repository/platform-tools_r37.0.3-win.zip'
        Sha256 = '89d108360a3bf2924d3bea837239edaccc22fd6ff5befd3787c4348a9fe4f09d'
        Entry = 'platform-tools/adb.exe'
        Extract = '.'
    }
)

foreach ($package in $packages) {
    $entry = Join-Path $tools $package.Entry
    $present = Test-Path -LiteralPath $entry -PathType Leaf
    if ($package.Name -eq 'JADX') {
        $present = $present -and (Test-Path -LiteralPath (Join-Path $tools 'jadx/jre/bin/java.exe'))
    }
    if ($present) {
        continue
    }
    if (-not $InstallMissing) {
        throw "$($package.Name) is missing. Run this script with -InstallMissing."
    }

    $cache = Join-Path $tools 'cache'
    New-Item -ItemType Directory -Path $cache -Force | Out-Null
    $archive = Join-Path $cache $package.File
    if (-not (Test-Path -LiteralPath $archive -PathType Leaf)) {
        $cached = $CacheDirectory |
            ForEach-Object { Join-Path $_ $package.File } |
            Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } |
            Select-Object -First 1
        $pending = $archive + '.download'
        if ($cached) {
            Copy-Item -LiteralPath $cached -Destination $pending
        } else {
            & curl.exe --fail --silent --show-error --location --max-time 300 --output $pending $package.Url
            if ($LASTEXITCODE -ne 0) {
                throw "Download failed for $($package.Name) with curl exit code $LASTEXITCODE."
            }
        }
        if ((Get-FileHash -LiteralPath $pending -Algorithm SHA256).Hash -ne $package.Sha256) {
            throw "Checksum mismatch for $($package.Name)."
        }
        Move-Item -LiteralPath $pending -Destination $archive
    }
    if ((Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash -ne $package.Sha256) {
        throw "Checksum mismatch for cached $($package.Name)."
    }
    if ($package.ContainsKey('Extract')) {
        Expand-Archive -LiteralPath $archive -DestinationPath (Join-Path $tools $package.Extract) -Force
    } else {
        Copy-Item -LiteralPath $archive -Destination $entry
    }
}

function Test-Version {
    param([string]$Expected, [string]$Executable, [string[]]$Arguments)
    $version = & $Executable @Arguments
    if ($LASTEXITCODE -ne 0 -or -not ($version -match [regex]::Escape($Expected))) {
        throw "Could not verify expected version $Expected for $Executable."
    }
    $version
}

$java = Join-Path $tools 'jadx/jre/bin/java.exe'
$jadx = Join-Path $tools 'jadx/lib/jadx-gui-1.5.7-all.jar'
$apktool = Join-Path $tools 'apktool_3.0.3.jar'
$adb = Join-Path $tools 'platform-tools/adb.exe'
Test-Version '1.5.7' $java @('-cp', $jadx, 'jadx.cli.JadxCLI', '--version')
Test-Version '3.0.3' $java @('-jar', $apktool, '--version')
Test-Version '37.0.3' $adb @('version')
