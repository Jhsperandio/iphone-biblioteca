<#
  Gera o instalador dist\iPhoneBiblioteca-Setup.exe (um arquivo só, com o app embutido).
  Usa o compilador C# do .NET Framework que já vem no Windows — nada para instalar.
  A versão vem do versao.txt (o robô do GitHub grava nele a versão da tag da release).
#>
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$dist = Join-Path $root 'dist'
New-Item -ItemType Directory -Force $dist | Out-Null

$version = (Get-Content (Join-Path $root 'versao.txt') -Raw).Trim()
if ($version -notmatch '^\d+\.\d+\.\d+$') { throw "versao.txt precisa ter o formato 1.2.3 (está: '$version')" }

$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe" }

# arquivos do app que vão dentro do instalador
$embed = 'iPhoneBiblioteca.ps1', 'IphoneShell.cs', 'iPhoneBibliotecaApp.cs', 'ui.html', 'iphone_helper.py',
         'Instalar.ps1', 'app.ico', 'versao.txt', 'Abrir iPhone Biblioteca.bat', 'Instalar iPhone Biblioteca.bat'
$res = foreach ($f in $embed) {
    $p = Join-Path $root $f
    if (-not (Test-Path $p)) { throw "faltando: $f" }
    "/resource:$p,app/$f"
}

# versão nos atributos do .exe (aparece em Propriedades › Detalhes)
$info = Join-Path ([IO.Path]::GetTempPath()) 'iphonebib_setup_info.cs'
Set-Content $info -Encoding UTF8 -Value @"
[assembly: System.Reflection.AssemblyTitle("iPhone Biblioteca — Instalador")]
[assembly: System.Reflection.AssemblyProduct("iPhone Biblioteca")]
[assembly: System.Reflection.AssemblyVersion("$version.0")]
[assembly: System.Reflection.AssemblyFileVersion("$version.0")]
"@

$out = Join-Path $dist 'iPhoneBiblioteca-Setup.exe'
$log = & $csc /nologo /target:winexe /optimize+ "/out:$out" "/win32icon:$(Join-Path $root 'app.ico')" `
    /r:System.Windows.Forms.dll /r:System.Drawing.dll @res (Join-Path $root 'Setup.cs') $info 2>&1
Remove-Item $info -ErrorAction SilentlyContinue
if ($LASTEXITCODE) { $log | Out-Host; throw 'falha ao compilar o instalador' }

$h = (Get-FileHash $out -Algorithm SHA256).Hash
Write-Host ("  ok  {0}  v{1}  ({2:N0} KB)  sha256 {3}" -f $out, $version, ((Get-Item $out).Length / 1KB), $h)
