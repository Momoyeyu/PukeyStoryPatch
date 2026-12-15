<#
.SYNOPSIS
    PukeyStoryPatch 一键校验、加密打包、本地部署与轻量发布包生成脚本
#>
param(
    [string]$Version = "0.2.0"
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$modDir = Join-Path $root "Mods\PukeyStoryPatch"
$assetsSrc = Join-Path $modDir "assets_src"
$jsonPath = Join-Path $assetsSrc "story_040.json"
$distDir = Join-Path $root "dist"
$zipPath = Join-Path $distDir "PukeyStoryPatch-v$Version.zip"
$stageDir = Join-Path $root "tmp\stage_story_mod"

Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "  PukeyStoryPatch One-Click Packager v$Version" -ForegroundColor Cyan
Write-Host "==========================================" -ForegroundColor Cyan

# 1. 校验 story_040.json 语法、节点跳转关系与素材文件完整性
Write-Host "`n[1/4] Validating story_040.json and referenced assets..." -ForegroundColor Yellow
$pyCheck = @"
import json, os, sys
assets_src = r'$assetsSrc'
json_path = r'$jsonPath'
with open(json_path, 'r', encoding='utf-8-sig') as f:
    data = json.load(f)
nodes = data.get('nodes')
if not isinstance(nodes, dict) or not nodes:
    sys.exit('ERROR: missing or empty "nodes" object')
start = data.get('start') or data.get('startNode')
if start not in nodes:
    sys.exit(f'ERROR: start node "{start}" not found in nodes')
errors = []
warnings = []
for nid, node in nodes.items():
    cg = node.get('cg')
    if cg:
        rel = cg.replace('pak://', '').lstrip('/\\')
        if not os.path.isfile(os.path.join(assets_src, rel)):
            warnings.append(f'Node [{nid}] missing CG file in assets_src: {rel}')
    for bk in ('bgm', 'bgm2'):
        bgm = node.get(bk)
        if isinstance(bgm, str) and bgm and bgm != 'stop':
            rel = bgm.replace('pak://', '').lstrip('/\\')
            if not os.path.isfile(os.path.join(assets_src, rel)):
                warnings.append(f'Node [{nid}] missing {bk} file in assets_src: {rel}')
    for idx, ln in enumerate(node.get('lines') or []):
        if isinstance(ln, dict):
            if ln.get('voice'):
                rel = ln['voice'].replace('pak://', '').lstrip('/\\')
                if not os.path.isfile(os.path.join(assets_src, rel)):
                    warnings.append(f'Node [{nid}] line #{idx+1} missing voice file: {rel}')
            for bk in ('bgm', 'bgm2'):
                lbgm = ln.get(bk)
                if isinstance(lbgm, str) and lbgm and lbgm != 'stop':
                    rel = lbgm.replace('pak://', '').lstrip('/\\')
                    if not os.path.isfile(os.path.join(assets_src, rel)):
                        warnings.append(f'Node [{nid}] line #{idx+1} missing {bk} file: {rel}')
    nxt = node.get('goto') if 'goto' in node else node.get('next')
    if nxt and nxt not in nodes:
        errors.append(f'Node [{nid}] goto/next -> "{nxt}" does not exist!')
    for c in (node.get('choices') or []):
        cnxt = c.get('goto') if 'goto' in c else c.get('next')
        if cnxt and cnxt not in nodes:
            errors.append(f'Node [{nid}] choice "{c.get("text") or c.get("label")}" -> "{cnxt}" does not exist!')
for w in warnings:
    print('  [WARN]', w)
if errors:
    for e in errors:
        print('  [ERR] ', e)
    sys.exit(1)
print(f'  OK: {len(nodes)} nodes validated (start="{start}")')
"@
$pyCheck | python -
if ($LASTEXITCODE -ne 0) { throw "story_040.json validation failed!" }

# 2. 加密打包 assets_src -> story_data.pukeypak
Write-Host "`n[2/4] Encrypting assets_src -> story_data.pukeypak..." -ForegroundColor Yellow
python (Join-Path $root "scripts\pack_story_assets.py")
if ($LASTEXITCODE -ne 0) { throw "pack_story_assets.py failed!" }

# 3. 同步至本地游戏目录
Write-Host "`n[3/4] Deploying to local game Mods folder..." -ForegroundColor Yellow
powershell -ExecutionPolicy Bypass -File (Join-Path $root "scripts\deploy.ps1") -ModsOnly

# 4. 生成轻量发布压缩包（仅含模组与框架，不含 UE4SS 与明文 assets_src）
Write-Host "`n[4/4] Building lightweight release zip: $zipPath" -ForegroundColor Yellow
if (Test-Path $stageDir) { Remove-Item $stageDir -Recurse -Force }
New-Item -ItemType Directory -Path "$stageDir\ue4ss\Mods\PukeyStoryPatch" -Force | Out-Null
New-Item -ItemType Directory -Path "$stageDir\ue4ss\Mods\shared\PukeyFramework" -Force | Out-Null

Copy-Item "$modDir\enabled.txt", "$modDir\mod.json", "$modDir\README.md", "$modDir\story_data.pukeypak" "$stageDir\ue4ss\Mods\PukeyStoryPatch\" -Force
if (Test-Path "$modDir\notice.txt") {
    Copy-Item "$modDir\notice.txt" "$stageDir\ue4ss\Mods\PukeyStoryPatch\" -Force
}
Copy-Item "$modDir\Scripts" "$stageDir\ue4ss\Mods\PukeyStoryPatch\" -Recurse -Force
Copy-Item "$root\ue4ss\Mods\shared\PukeyFramework\*" "$stageDir\ue4ss\Mods\shared\PukeyFramework\" -Recurse -Force

if (-not (Test-Path $distDir)) { New-Item -ItemType Directory -Path $distDir -Force | Out-Null }
if (Test-Path $zipPath) { Remove-Item $zipPath -Force }
Compress-Archive -Path "$stageDir\*" -DestinationPath $zipPath -CompressionLevel Optimal
Remove-Item $stageDir -Recurse -Force

$info = Get-Item $zipPath
Write-Host "`n==========================================" -ForegroundColor Green
Write-Host "  DONE! Output: $($info.FullName)" -ForegroundColor Green
Write-Host "  Size: $($info.Length) bytes" -ForegroundColor Green
Write-Host "==========================================" -ForegroundColor Green
