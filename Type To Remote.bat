@echo off
title Type To Remote
rem One click: type the clipboard into whichever window you switch to next.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0type-to-remote.ps1" -Clipboard -Speed auto
set RC=%errorlevel%
if %RC% neq 0 if %RC% neq 130 pause
exit /b %RC%
