@echo off
title Type To Remote - From File
set /p INPUT_FILE=Text file path: 
if "%INPUT_FILE%"=="" exit /b 1
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0type-to-remote.ps1" -File "%INPUT_FILE%" -Speed auto
set RC=%errorlevel%
if %RC% neq 0 if %RC% neq 130 pause
exit /b %RC%
