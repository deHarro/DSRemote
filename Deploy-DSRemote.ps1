# DSRemote - portable Windows 64-bit release (Qt 5.15.2 / MinGW 8.1).
# Uses the successful windeployqt invocation (without --release/--no-plugins).
# IMPORTANT: Uses the EXISTING sibling Distribution folder.
# LICENSES, THIRD-PARTY-NOTICES.txt, and other existing release files are preserved.
# Usage:
# powershell.exe -NoProfile -ExecutionPolicy Bypass -File ".\Deploy-DSRemote-v5.ps1"
# Optional: -CompilerBin 'F:\Programme\Qt\Tools\mingw810_64\bin'

[CmdletBinding()]
param(
    [string]$ProjectRoot = '',
    [string]$QtBin = 'F:\Programme\Qt\5.15.2\mingw81_64\bin',
    [string]$CompilerBin = '',
    [string]$Executable = '',
    [string]$OutputRoot = ''
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Require-File([string]$Path, [string]$Description) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "$Description nicht gefunden: $Path"
    }
}

# Determine the source directory at runtime (PowerShell 5.1 compatible).
if ([string]::IsNullOrWhiteSpace($ProjectRoot)) {
    if (-not [string]::IsNullOrWhiteSpace($PSScriptRoot)) {
        $ProjectRoot = $PSScriptRoot
    } else {
        $ProjectRoot = (Get-Location).Path
    }
}
$ProjectRoot = [System.IO.Path]::GetFullPath($ProjectRoot)
$QtBin = [System.IO.Path]::GetFullPath($QtBin)
$QtPrefix = Split-Path -Parent $QtBin
$QtRoot = Split-Path -Parent (Split-Path -Parent $QtPrefix)

if ([string]::IsNullOrWhiteSpace($Executable)) {
    $Executable = Join-Path $ProjectRoot 'build\Desktop_Qt_5_15_2_MinGW_64_bit-Release\release\dsremote.exe'
}
$Executable = [System.IO.Path]::GetFullPath($Executable)

if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path (Split-Path -Parent $ProjectRoot) 'Distribution'
}
$OutputRoot = [System.IO.Path]::GetFullPath($OutputRoot)
$Stage = $OutputRoot
# ZIP must be outside Distribution to avoid including itself.
$Zip = Join-Path (Split-Path -Parent $OutputRoot) 'DSRemote-Win64-Qt5.15.2.zip'
$DeployTool = Join-Path $QtBin 'windeployqt.exe'

# Never allow deployment on top of source files or the Qt installation.
# This script updates the distribution in place and DOES NOT wipe the folder.
if ($Stage.Equals($ProjectRoot, [System.StringComparison]::OrdinalIgnoreCase) -or
    $Stage.StartsWith($ProjectRoot.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
    $Stage.Equals($QtPrefix, [System.StringComparison]::OrdinalIgnoreCase) -or
    $QtPrefix.StartsWith($Stage.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase) -or
    $Executable.StartsWith($Stage.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase)) {
    throw 'Unsicherer Zielpfad; Quellcode oder Qt-Installation duerfen nicht ueberschrieben werden.'
}

Require-File $Executable 'Release-EXE'
Require-File $DeployTool 'windeployqt.exe'
Require-File (Join-Path $QtPrefix 'plugins\platforms\qwindows.dll') 'Qt-Plattformplugin qwindows.dll'

# Find one matching MinGW directory that contains g++.exe and ALL runtime DLLs.
# Do not mix DLLs from different compiler installations.
$CandidateBins = @()
if (-not [string]::IsNullOrWhiteSpace($CompilerBin)) {
    $CandidateBins += [System.IO.Path]::GetFullPath($CompilerBin)
}
$CandidateBins += (Join-Path $QtRoot 'Tools\mingw810_64\bin')
$GppOnPath = Get-Command 'g++.exe' -ErrorAction SilentlyContinue
if ($null -ne $GppOnPath) {
    $CandidateBins += (Split-Path -Parent $GppOnPath.Source)
}

$RuntimeDlls = @('libgcc_s_seh-1.dll', 'libstdc++-6.dll', 'libwinpthread-1.dll')
$FoundCompilerBin = $null
foreach ($Dir in ($CandidateBins | Select-Object -Unique)) {
    if (-not (Test-Path -LiteralPath (Join-Path $Dir 'g++.exe') -PathType Leaf)) { continue }
    $AllPresent = $true
    foreach ($Name in $RuntimeDlls) {
        if (-not (Test-Path -LiteralPath (Join-Path $Dir $Name) -PathType Leaf)) {
            $AllPresent = $false
            break
        }
    }
    if ($AllPresent) {
        $FoundCompilerBin = $Dir
        break
    }
}
if ($null -eq $FoundCompilerBin) {
    throw "MinGW 8.1 (g++.exe und Laufzeit-DLLs) nicht gefunden. Bitte -CompilerBin '...\mingw810_64\bin' angeben."
}

Write-Host "Projekt: $ProjectRoot" -ForegroundColor DarkGray
Write-Host "Qt:      $QtPrefix" -ForegroundColor DarkGray
Write-Host "MinGW:   $FoundCompilerBin" -ForegroundColor DarkGray
Write-Host "EXE:     $Executable" -ForegroundColor DarkGray
Write-Host "Ziel:    $Stage" -ForegroundColor DarkGray
Write-Host "ZIP:     $Zip" -ForegroundColor DarkGray

# Preserve the existing licenses/ and THIRD-PARTY-NOTICES.txt.
New-Item -ItemType Directory -Path $Stage -Force | Out-Null
Copy-Item -LiteralPath $Executable -Destination (Join-Path $Stage 'dsremote.exe') -Force

Write-Host '[1/5] windeployqt: Qt-DLLs und Plugins ...' -ForegroundColor Cyan
$OldPath = $env:PATH
try {
    $env:PATH = "$QtBin;$FoundCompilerBin;$OldPath"
    & $DeployTool --no-translations --dir $Stage (Join-Path $Stage 'dsremote.exe')
    if ($LASTEXITCODE -ne 0) {
        throw "windeployqt fehlgeschlagen (Exitcode $LASTEXITCODE)."
    }
}
finally {
    $env:PATH = $OldPath
}

Write-Host '[2/5] Zusätzliche Qt-Laufzeit und Plugins prüfen ...' -ForegroundColor Cyan
foreach ($Name in @('Qt5Core.dll', 'Qt5Gui.dll', 'Qt5Widgets.dll', 'platforms\qwindows.dll')) {
    Require-File (Join-Path $Stage $Name) "Qt-Paketdatei $Name"
}
# Network is configured in dsremote.pro; it may be loaded indirectly at runtime.
$NetworkDll = Join-Path $QtBin 'Qt5Network.dll'
if ((Test-Path -LiteralPath $NetworkDll -PathType Leaf) -and
    (-not (Test-Path -LiteralPath (Join-Path $Stage 'Qt5Network.dll') -PathType Leaf))) {
    Copy-Item -LiteralPath $NetworkDll -Destination $Stage -Force
}

# Use local plugin directories even on machines that have a different Qt installed.
@'
[Paths]
Prefix=.
Plugins=.
'@ | Set-Content -LiteralPath (Join-Path $Stage 'qt.conf') -Encoding ASCII

Write-Host '[3/5] MinGW-Laufzeitdateien vollständig ergänzen ...' -ForegroundColor Cyan
foreach ($Name in $RuntimeDlls) {
    Copy-Item -LiteralPath (Join-Path $FoundCompilerBin $Name) -Destination (Join-Path $Stage $Name) -Force
}

Write-Host '[4/5] Bereits vorhandene Lizenzdokumentation pruefen (unveraendert lassen) ...' -ForegroundColor Cyan
foreach ($Name in @(
    'THIRD-PARTY-NOTICES.txt',
    'licenses\LICENSE-GPLv3.txt',
    'licenses\LICENSE-Qt-LGPLv3.txt',
    'licenses\Qt-ThirdParty-Attributions.txt'
)) {
    Require-File (Join-Path $Stage $Name) "Vorhandene Lizenzdatei $Name"
}

Write-Host '[5/5] ZIP-Paket aus Distribution-Inhalt erstellen ...' -ForegroundColor Cyan
# Use ZipFile so the content is at ZIP root, not in an additional Distribution folder.
# Create a temporary ZIP first, preserving any previous ZIP until the new one succeeds.
Add-Type -AssemblyName System.IO.Compression.FileSystem
$TempZip = $Zip + '.tmp'
if (Test-Path -LiteralPath $TempZip) {
    Remove-Item -LiteralPath $TempZip -Force -ErrorAction Stop
}
try {
    [System.IO.Compression.ZipFile]::CreateFromDirectory(
        $Stage, $TempZip, [System.IO.Compression.CompressionLevel]::Optimal, $false
    )
    Require-File $TempZip 'Neues ZIP-Paket'
    if (Test-Path -LiteralPath $Zip) {
        Remove-Item -LiteralPath $Zip -Force -ErrorAction Stop
    }
    Move-Item -LiteralPath $TempZip -Destination $Zip -ErrorAction Stop
} finally {
    if (Test-Path -LiteralPath $TempZip) {
        Remove-Item -LiteralPath $TempZip -Force
    }
}
Require-File $Zip 'ZIP-Paket'

foreach ($Name in (@('dsremote.exe', 'Qt5Core.dll', 'Qt5Gui.dll', 'Qt5Widgets.dll', 'platforms\qwindows.dll', 'qt.conf') + $RuntimeDlls)) {
    Require-File (Join-Path $Stage $Name) "Abschließende Paketpruefung $Name"
}

Write-Host "Fertig: $Stage" -ForegroundColor Green
Write-Host "ZIP:    $Zip" -ForegroundColor Green
Write-Host 'Bestehende Lizenzdokumentation wurde nicht veraendert.' -ForegroundColor DarkGray
Write-Host 'Vor GitHub-Upload: neuen Build kurz starten und Rigol-LAN-Funktion pruefen.' -ForegroundColor Yellow
