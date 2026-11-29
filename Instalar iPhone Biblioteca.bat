@echo off
chcp 65001 >nul
title Instalar iPhone Biblioteca
cd /d "%~dp0"
where pwsh >nul 2>nul && (
  pwsh -NoProfile -ExecutionPolicy Bypass -File "Instalar.ps1"
) || (
  powershell -NoProfile -ExecutionPolicy Bypass -File "Instalar.ps1"
)
echo.
pause
