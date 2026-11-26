@echo off
cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0web\server.ps1"
rem Keep the window open only if the server failed, so the error can be read.
if errorlevel 1 pause
