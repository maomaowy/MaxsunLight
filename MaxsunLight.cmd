@echo off
setlocal
title MaxsunLight
fltmc >nul 2>&1
if not errorlevel 1 goto run
echo Requesting administrator rights...
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
exit /b
:run
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0MaxsunLight.ps1" %*
if errorlevel 1 pause
