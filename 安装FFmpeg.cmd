@echo off
chcp 65001 >nul
winget install --id Gyan.FFmpeg -e
echo.
echo Close this window after installation, then open the video conversion launcher again.
pause
