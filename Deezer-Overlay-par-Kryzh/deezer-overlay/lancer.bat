@echo off
rem Deezer Overlay - par Kryzh
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0deezer_overlay.ps1"
pause
