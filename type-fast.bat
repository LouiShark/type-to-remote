@echo off
title Type To Remote - fast
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0type-to-remote.ps1" -Clipboard -Speed fast
set RC=%errorlevel%
if %RC% neq 0 if %RC% neq 130 pause
exit /b %RC%
