# PukeyStoryPatch

> **非官方粉丝衍生作品 / Unofficial Fan-made Derivative Work**：本项目与 WHO YOU / Alliance Arts Inc. 无任何关联，亦不代表任何官方内容。需正版《PUKEY GODDESS SHOT TRICK》。

Unofficial fan-made story continuation patch engine & packaging kit for **PUKEY GODDESS SHOT TRICK** (UE 5.8 / UE4SS v4.0.0+ / PukeyFramework v0.6.0+).

## Structure

- `ue4ss/Mods/shared/PukeyFramework/` — Core framework source (JSON story graph engine, media, encrypted `.pukeypak` container and native UMG hooks).
- `ue4ss/Mods/PukeyModFramework/` — Framework loader & gothic UI assets.
- `Mods/PukeyStoryPatch/` — **Code-only story patch template**. Private media/JSON belong under local `assets_src/` and are intentionally git-ignored.
- `scripts/` — Story asset packager plus safe one-click install/uninstall scripts.

## 玩家安装 / Player installation

前置条件：已安装 RE-UE4SS v4.0.0+ 与 **PukeyModKit v0.6.0+**。本安装器不会下载、覆盖或升级这些前置组件。

1. 双击 `scripts/一键安装.bat`。脚本会从 Steam 注册表及 `libraryfolders.vdf` 自动查找游戏。
2. 若自动检测失败，在 PowerShell 中手动指定游戏的 Win64 目录：

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1 `
     -GameBinDir "G:\steam\steamapps\common\PUKEY_GODDESS_SHOT_TRICK\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64"
   ```

3. 启动游戏。安装 **PukeyModManager** 后，首页与游戏内都会显示可自动避让原生按钮的「模组管理」入口，也可按 **F7** 打开或关闭统一管理页，查看资源状态并开关剧情补丁。未安装管理器时，**F12** 仍可直接开关补丁。状态保存到模组目录的 `.story_patch_disabled`，也可在 UE4SS 控制台使用 `psp_toggle` 和 `psp_status`。

关闭补丁会立即撤销标题入口、图片替换及后续剧情接管。若正在播放自定义剧情，会让当前剧情安全播完，期间不会触发新的替换或接管，不强制中断或修改原版流程。

> **资源说明**：上游仓库当前提供的是开发模板，不包含 `story_data.pukeypak` 或 `assets_src/story_040.json`。缺少资源时 Lua 模组仍可安全加载，但补丁功能保持关闭，不会显示空标题遮罩。安装已有资源包时，安装器会保留目标目录中的资源文件。

## 一键卸载 / Safe uninstall

关闭游戏后双击 `scripts/一键卸载.bat`，或运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\uninstall.ps1 -GameBinDir "...\Binaries\Win64"
```

卸载只会：

- 将 `ue4ss/Mods/PukeyStoryPatch/` 移到 `ue4ss/Backups/PukeyStoryPatch/<时间戳>/`，保留资源、配置和开关状态；
- 备份 `mods.txt`，然后只移除 `PukeyStoryPatch` 自己的登记行。

不会删除或覆盖游戏本体、RE-UE4SS、PukeyFramework、其他模组及其配置。安装更新前也会自动备份旧版本和 `mods.txt`。

## 作者打包 / Development

1. Prepare local `Mods/PukeyStoryPatch/assets_src/` (`story_040.json`, `events/`, `voices/`, `bgm/`, `title_banner.png`) and optional `notice.txt`.
2. Run `scripts/一键打包剧情补丁.bat` to validate assets, generate `story_data.pukeypak`, deploy through the safe installer, and create a distributable archive in `dist/`.
