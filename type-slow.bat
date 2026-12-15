@echo off
title Type To Remote - slow
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0type-to-remote.ps1" -Clipboard -Speed slow
set RC=%errorlevel%
if %RC% neq 0 if %RC% neq 130 pause
exit /b %RC%
