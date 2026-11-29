<#
  Gera o instalador dist\iPhoneBiblioteca-Setup.exe (um arquivo só, com o app embutido).
  Usa o compilador C# do .NET Framework que já vem no Windows — nada para instalar.
#>
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null

$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe" }

# arquivos do app que vão dentro do instalador
$embed = 'iPhoneBiblioteca.ps1', 'IphoneShell.cs', 'iPhoneBibliotecaApp.cs', 'ui.html', 'iphone_helper.py',
         'Instalar.ps1', 'app.ico', 'Abrir iPhone Biblioteca.bat', 'Instalar iPhone Biblioteca.bat'
$res = foreach ($f in $embed) {
    $p = Join-Path $root $f
    if (-not (Test-Path $p)) { throw "faltando: $f" }
    "/resource:$p,app/$f"
}

$out = Join-Path $dist 'iPhoneBiblioteca-Setup.exe'
$log = & $csc /nologo /target:winexe /optimize+ "/out:$out" "/win32icon:$(Join-Path $root 'app.ico')" `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll @res (Join-Path $root 'Setup.cs') 2>&1
if ($LASTEXITCODE) { $log | Out-Host; throw 'falha ao compilar o instalador' }

$h = (Get-FileHash $out -Algorithm SHA256).Hash
Write-Host ("  ok  {0}  ({1:N0} KB)  sha256 {2}" -f $out, ((Get-Item $out).Length / 1KB), $h)
