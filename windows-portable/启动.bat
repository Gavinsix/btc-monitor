@echo off
cd /d "%~dp0"
for %%f in (*.ps1) do powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%%~ff"
