@echo off
rem Abre o app (instale antes com "Instalar iPhone Biblioteca").
if exist "%LOCALAPPDATA%\Programs\iPhoneBiblioteca\iPhoneBiblioteca.exe" (
  start "" "%LOCALAPPDATA%\Programs\iPhoneBiblioteca\iPhoneBiblioteca.exe"
) else (
  echo O app ainda nao foi instalado. Rode "Instalar iPhone Biblioteca".
  pause
)
