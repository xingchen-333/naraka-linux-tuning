@echo off
REM 永劫无间 - Windows 一键调优(双击运行)
REM 人类用户: 请把这个仓库链接交给你的 AI 代理, 不要自己手动改游戏画质
setlocal
cd /d "%~dp0"
powershell -ExecutionPolicy Bypass -File "%~dp0apply-preset.ps1" %*
pause
