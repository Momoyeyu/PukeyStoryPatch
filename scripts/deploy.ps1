param(
    [string]$GameBinDir = "",
    [switch]$ModsOnly
)

# Compatibility entry point for build_story_patch.ps1.
# The safe installer always deploys only this mod and never replaces RE-UE4SS or PukeyFramework.
& (Join-Path $PSScriptRoot "install.ps1") -GameBinDir $GameBinDir
exit $LASTEXITCODE
