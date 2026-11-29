@echo off
rem Abre o app sem janela de console (o que faltar e instalado antes).
cd /d "%~dp0"
where pwsh >nul 2>nul && (
  start "" conhost --headless pwsh -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0iPhoneBiblioteca.ps1"
) || (
  start "" conhost --headless powershell -NoProfile -STA -ExecutionPolicy Bypass -File "%~dp0iPhoneBiblioteca.ps1"
)
