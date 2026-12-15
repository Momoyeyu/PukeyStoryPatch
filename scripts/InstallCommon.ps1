$ErrorActionPreference = "Stop"

function Resolve-GameBinDir {
    param([string]$GameBinDir)

    $relativeBin = "steamapps\common\PUKEY_GODDESS_SHOT_TRICK\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64"
    $exeName = "PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe"

    if ($GameBinDir) {
        $resolved = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($GameBinDir)
        if (Test-Path (Join-Path $resolved $exeName)) {
            return $resolved
        }
        throw "Game executable not found under: $resolved"
    }

    $steamRoots = @()
    try {
        $steamKey = Get-ItemProperty -Path "HKCU:\Software\Valve\Steam" -ErrorAction Stop
        if ($steamKey.SteamPath) { $steamRoots += [string]$steamKey.SteamPath }
    } catch { }

    if ($env:STEAM_PATH) { $steamRoots += $env:STEAM_PATH }
    $steamRoots += @(
        "${env:ProgramFiles(x86)}\Steam",
        "${env:ProgramFiles}\Steam"
    )

    $libraryRoots = @($steamRoots)
    foreach ($steamRoot in $steamRoots) {
        if (-not $steamRoot) { continue }
        $libraryVdf = Join-Path $steamRoot "steamapps\libraryfolders.vdf"
        if (-not (Test-Path $libraryVdf)) { continue }
        $vdf = [IO.File]::ReadAllText($libraryVdf)
        foreach ($match in [regex]::Matches($vdf, '"path"\s+"([^"]+)"')) {
            $libraryRoots += ($match.Groups[1].Value -replace '\\\\', '\')
        }
    }

    foreach ($libraryRoot in ($libraryRoots | Select-Object -Unique)) {
        if (-not $libraryRoot) { continue }
        $candidate = Join-Path $libraryRoot $relativeBin
        if (Test-Path (Join-Path $candidate $exeName)) {
            return $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($candidate)
        }
    }

    throw "Could not auto-detect the game. Re-run with -GameBinDir '...\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64'."
}

function Assert-GameClosed {
    param([string]$GameBinDir)

    $targetExe = Join-Path $GameBinDir "PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe"
    $processes = Get-Process -Name "PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping" -ErrorAction SilentlyContinue
    foreach ($process in $processes) {
        if ($process.Path -and ([IO.Path]::GetFullPath($process.Path) -eq [IO.Path]::GetFullPath($targetExe))) {
            throw "The game is running. Close it before installing or uninstalling PukeyStoryPatch."
        }
    }
}

function New-StoryBackupDir {
    param([string]$GameBinDir)

    $stamp = (Get-Date -Format "yyyyMMdd-HHmmss") + "-" + (Get-Random -Maximum 9999).ToString("0000")
    $backupDir = Join-Path $GameBinDir "ue4ss\Backups\PukeyStoryPatch\$stamp"
    New-Item -ItemType Directory -Path $backupDir -Force | Out-Null
    return $backupDir
}

function Backup-ModsTxt {
    param([string]$ModsTxtPath, [string]$BackupDir)

    if (Test-Path $ModsTxtPath) {
        Copy-Item -Path $ModsTxtPath -Destination (Join-Path $BackupDir "mods.txt") -Force
    }
}

function Set-StoryModRegistration {
    param([string]$ModsTxtPath)

    if (-not (Test-Path $ModsTxtPath)) {
        throw "UE4SS mods.txt not found: $ModsTxtPath. Install RE-UE4SS and PukeyModKit first."
    }

    $content = [IO.File]::ReadAllText($ModsTxtPath)
    $pattern = '(?m)^[ \t]*PukeyStoryPatch[ \t]*:[ \t]*[01][ \t]*\r?$'
    $entry = "PukeyStoryPatch : 1"

    if ([regex]::IsMatch($content, $pattern)) {
        $content = [regex]::Replace($content, $pattern, $entry)
    } elseif ($content -match '(?m)^; Built-in keybinds') {
        $content = $content -replace '(?m)^; Built-in keybinds', "$entry`r`n`r`n; Built-in keybinds"
    } else {
        $content = $content.TrimEnd() + "`r`n`r`n$entry`r`n"
    }

    [IO.File]::WriteAllText($ModsTxtPath, $content, (New-Object Text.UTF8Encoding($false)))
}

function Remove-StoryModRegistration {
    param([string]$ModsTxtPath)

    if (-not (Test-Path $ModsTxtPath)) { return }
    $content = [IO.File]::ReadAllText($ModsTxtPath)
    $pattern = '(?m)^[ \t]*PukeyStoryPatch[ \t]*:[ \t]*[01][ \t]*(?:\r?\n|$)'
    $content = [regex]::Replace($content, $pattern, '')
    [IO.File]::WriteAllText($ModsTxtPath, $content, (New-Object Text.UTF8Encoding($false)))
}
