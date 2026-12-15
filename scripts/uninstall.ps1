param(
    [string]$GameBinDir = ""
)

$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "InstallCommon.ps1")

$GameBinDir = Resolve-GameBinDir -GameBinDir $GameBinDir
$TargetMods = Join-Path $GameBinDir "ue4ss\Mods"
$TargetMod = Join-Path $TargetMods "PukeyStoryPatch"
$ModsTxt = Join-Path $TargetMods "mods.txt"

Assert-GameClosed -GameBinDir $GameBinDir

if (-not (Test-Path $TargetMod) -and -not (Test-Path $ModsTxt)) {
    Write-Host "PukeyStoryPatch is not installed; nothing to do."
    return
}

Write-Host "[1/3] Creating a reversible backup..."
$backupDir = New-StoryBackupDir -GameBinDir $GameBinDir
Backup-ModsTxt -ModsTxtPath $ModsTxt -BackupDir $backupDir

Write-Host "[2/3] Moving only PukeyStoryPatch to the backup directory..."
if (Test-Path $TargetMod) {
    Move-Item -Path $TargetMod -Destination (Join-Path $backupDir "PukeyStoryPatch")
}

Write-Host "[3/3] Removing only the PukeyStoryPatch registration line..."
Remove-StoryModRegistration -ModsTxtPath $ModsTxt

Write-Host "`nUninstall complete." -ForegroundColor Green
Write-Host "Backup (including resources and toggle state): $backupDir"
Write-Host "RE-UE4SS, PukeyFramework, other mods, and all game files were left untouched."
