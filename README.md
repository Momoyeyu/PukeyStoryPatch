# PukeyStoryPatch

Unofficial fan-made story continuation patch engine & packaging kit for **PUKEY GODDESS SHOT TRICK** (UE 5.8 / UE4SS v4.0.0+ / PukeyFramework).

## Structure

- `ue4ss/Mods/shared/PukeyFramework/` — Core framework (JSON story graph engine, dual-BGM + padded voice audio, encrypted `.pukeypak` virtual asset container, 16:9 safe-area scaling & native UMG hooks)
- `ue4ss/Mods/PukeyModFramework/` — Framework loader & gothic UI assets
- `Mods/PukeyStoryPatch/` — Clean code-only template for the story patch mod (place your own media/JSON under local `assets_src/` which is git-ignored)
- `scripts/` — One-click `.pukeypak` packager (`一键打包剧情补丁.bat` / `build_story_patch.ps1` / `pack_story_assets.py`)

## Usage

1. Prepare your local `Mods/PukeyStoryPatch/assets_src/` (`story_040.json`, `events/`, `voices/`, `bgm/`, `title_banner.png`) and optional `notice.txt`.
2. Run `scripts/一键打包剧情补丁.bat` to generate `story_data.pukeypak` and a distributable release archive in `dist/`.
