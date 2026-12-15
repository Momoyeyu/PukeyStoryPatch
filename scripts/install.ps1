param(
    [string]$GameBinDir = "",
    [switch]$StartDisabled
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "InstallCommon.ps1")

$RepoRoot = Split-Path -Parent $PSScriptRoot
$SourceMod = Join-Path $RepoRoot "Mods\PukeyStoryPatch"
$GameBinDir = Resolve-GameBinDir -GameBinDir $GameBinDir
$TargetUe4ss = Join-Path $GameBinDir "ue4ss"
$TargetMods = Join-Path $TargetUe4ss "Mods"
$TargetMod = Join-Path $TargetMods "PukeyStoryPatch"
$ModsTxt = Join-Path $TargetMods "mods.txt"
$Framework = Join-Path $TargetMods "shared\PukeyFramework\PukeyFramework.lua"

Assert-GameClosed -GameBinDir $GameBinDir

if (-not (Test-Path $SourceMod)) {
    throw "Source mod directory not found: $SourceMod"
}
if (-not (Test-Path (Join-Path $GameBinDir "dwmapi.dll")) -or -not (Test-Path (Join-Path $TargetUe4ss "UE4SS.dll"))) {
    throw "RE-UE4SS is not installed. Install the PukeyModKit Player Bundle first; this installer will not replace it."
}
if (-not (Test-Path $Framework)) {
    throw "PukeyFramework is not installed. Install PukeyModKit v0.6.0 or newer first."
}

$frameworkText = [IO.File]::ReadAllText($Framework)
$versionMatch = [regex]::Match($frameworkText, 'Version\s*=\s*"(\d+)\.(\d+)\.(\d+)"')
if (-not $versionMatch.Success) {
    throw "Could not determine the installed PukeyFramework version."
}
$frameworkVersion = [version]::new([int]$versionMatch.Groups[1].Value, [int]$versionMatch.Groups[2].Value, [int]$versionMatch.Groups[3].Value)
if ($frameworkVersion -lt [version]::new(0, 6, 0)) {
    throw "PukeyFramework v0.6.0 or newer is required; found v$frameworkVersion."
}

Write-Host "[1/4] Backing up the previous story mod and mods.txt (if present)..."
$backupDir = New-StoryBackupDir -GameBinDir $GameBinDir
$previousModBackup = Join-Path $backupDir "PukeyStoryPatch"
if (Test-Path $TargetMod) {
    Copy-Item -Path $TargetMod -Destination $previousModBackup -Recurse -Force
}
Backup-ModsTxt -ModsTxtPath $ModsTxt -BackupDir $backupDir

Write-Host "[2/4] Installing PukeyStoryPatch without touching shared framework files..."
New-Item -ItemType Directory -Path $TargetMod -Force | Out-Null
Copy-Item -Path (Join-Path $SourceMod "*") -Destination $TargetMod -Recurse -Force

# The source package may contain a newer official resource bundle. Preserve
# player-supplied resources on reinstall; use uninstall first for a clean resource upgrade.
if (Test-Path $previousModBackup) {
    $previousPak = Join-Path $previousModBackup "story_data.pukeypak"
    if (Test-Path $previousPak) {
        Copy-Item -Path $previousPak -Destination (Join-Path $TargetMod "story_data.pukeypak") -Force
    }
    $previousAssets = Join-Path $previousModBackup "assets_src"
    if (Test-Path $previousAssets) {
        Copy-Item -Path $previousAssets -Destination $TargetMod -Recurse -Force
    }
    Write-Host "Existing story resources were preserved."
}
if ($StartDisabled) {
    [IO.File]::WriteAllText((Join-Path $TargetMod ".story_patch_disabled"), "disabled=1`n", (New-Object Text.UTF8Encoding($false)))
}

Write-Host "[3/4] Registering only PukeyStoryPatch in mods.txt..."
Set-StoryModRegistration -ModsTxtPath $ModsTxt

Write-Host "[4/4] Verifying installation..."
$required = @(
    (Join-Path $TargetMod "Scripts\main.lua"),
    (Join-Path $TargetMod "Scripts\config\patch_config.lua"),
    (Join-Path $TargetMod "mod.json")
)
foreach ($path in $required) {
    if (-not (Test-Path $path)) { throw "Installation verification failed: $path" }
}

$hasPak = Test-Path (Join-Path $TargetMod "story_data.pukeypak")
$hasLooseJson = Test-Path (Join-Path $TargetMod "assets_src\story_040.json")
Write-Host "`nInstall complete: $TargetMod" -ForegroundColor Green
Write-Host "Backup: $backupDir"
Write-Host "In-game toggle: visual Mod Manager when installed; standalone F12 or console command psp_toggle otherwise"
if (-not $hasPak -and -not $hasLooseJson) {
    Write-Warning "This repository is a code-only template. No story_data.pukeypak or assets_src/story_040.json was found, so story features will remain inactive until resources are supplied."
}
Write-Host "No game files, RE-UE4SS files, shared framework files, or other mods were changed."
