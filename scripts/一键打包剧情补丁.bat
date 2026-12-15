@echo off
chcp 65001 >nul
powershell -ExecutionPolicy Bypass -File "%~dp0build_story_patch.ps1"
echo.
pause
