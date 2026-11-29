<#
  Instalador do iPhone Biblioteca.
  - Copia o app para %LOCALAPPDATA%\Programs\iPhoneBiblioteca
  - Instala o que faltar: Python 3, app "Dispositivos Apple" (Microsoft Store) e o componente do iPhone
  - Cria atalhos na Área de Trabalho e no Menu Iniciar
  Pode rodar quantas vezes quiser: o que já está instalado é pulado.

  -SoDependencias : só confere/instala as dependências (usado pelo app ao abrir)
#>
param([switch]$SoDependencias)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$Src     = $PSScriptRoot
$AppDir  = Join-Path $env:LOCALAPPDATA 'Programs\iPhoneBiblioteca'
$Data    = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca'
$Venv    = Join-Path $Data 'venv'
$VenvPy  = Join-Path $Venv 'Scripts\python.exe'
$PyPkg   = 'pymobiledevice3==11.66.1'
$WvPkg   = '1.0.2903.40'
$WvSha   = 'EF128016DD1E51C59178C827ED5B8AA3322C57AFA8675D930F8109505542AD74'  # SHA-256 do pacote oficial
$Files   = 'iPhoneBiblioteca.ps1', 'IphoneShell.cs', 'ui.html', 'iphone_helper.py', 'Instalar.ps1', 'iPhoneBibliotecaApp.cs', 'app.ico', 'versao.txt', 'Abrir iPhone Biblioteca.bat', 'Instalar iPhone Biblioteca.bat'

function Step($t)  { Write-Host "`n  $t" -ForegroundColor Cyan }
function Ok($t)    { Write-Host "    ✓ $t" -ForegroundColor Green }
function Info($t)  { Write-Host "    $t" -ForegroundColor DarkGray }
function Fail($t)  { Write-Host "    ✗ $t" -ForegroundColor Red; $script:Failed = $true }
$Failed = $false

function Test-Winget { [bool](Get-Command winget -ErrorAction SilentlyContinue) }

function Find-Python {
    # devolve @{ Exe; Pre } (Pre = '-3' para o lançador py.exe) ou $null
    $cands = @()
    $c = Get-Command py -ErrorAction SilentlyContinue; if ($c) { $cands += @{ Exe = $c.Source; Pre = @('-3') } }
    $c = Get-Command python -ErrorAction SilentlyContinue | Where-Object { $_.Source -notmatch 'WindowsApps' }
    if ($c) { $cands += @{ Exe = $c.Source; Pre = @() } }
    Get-ChildItem "$env:LOCALAPPDATA\Programs\Python\Python3*\python.exe", "$env:ProgramFiles\Python3*\python.exe" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | ForEach-Object { $cands += @{ Exe = $_.FullName; Pre = @() } }
    foreach ($p in $cands) {
        try {
            $a = $p.Pre + @('-c', "import sys;print('%d.%d'%sys.version_info[:2])")
            $v = & $p.Exe @a 2>$null
            if ($v -and [version]"$v" -ge [version]'3.9') { return $p }
        } catch { }
    }
    return $null
}

Write-Host ''
Write-Host '  iPhone Biblioteca — instalação' -ForegroundColor White
Write-Host '  ──────────────────────────────'

# ---------------------------------------------------------------- 1. arquivos do app
if (-not $SoDependencias) {
    Step '1. Copiando o app'
    New-Item -ItemType Directory -Force $AppDir | Out-Null
    if ((Resolve-Path $Src).Path.TrimEnd('\') -ne (Resolve-Path $AppDir).Path.TrimEnd('\')) {
        foreach ($f in $Files) {
            $p = Join-Path $Src $f
            if (Test-Path $p) { Copy-Item $p $AppDir -Force } else { Info "(faltando no pacote: $f)" }
        }
    }
    Ok $AppDir
}

# ---------------------------------------------------------------- 2. Python
Step '2. Python 3'
$py = Find-Python
if ($py) { Ok "já instalado ($($py.Exe))" }
elseif (-not (Test-Winget)) { Fail 'Python não encontrado e o winget não está disponível. Instale o Python em python.org e rode de novo.' }
else {
    Info 'instalando Python 3.13 (pode levar alguns minutos)…'
    winget install -e --id Python.Python.3.13 --scope user --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null
    $py = Find-Python
    if ($py) { Ok 'instalado' } else { Fail 'não consegui instalar o Python.' }
}

# ---------------------------------------------------------------- 3. Dispositivos Apple
Step '3. App "Dispositivos Apple" (driver e serviço da Apple)'
if (Get-AppxPackage -Name 'AppleInc.AppleDevices' -ErrorAction SilentlyContinue) { Ok 'já instalado' }
elseif (-not (Test-Winget)) { Fail 'winget indisponível. Instale "Dispositivos Apple" pela Microsoft Store.' }
else {
    Info 'instalando pela Microsoft Store…'
    winget install --id 9NP83LWLPZ9K --source msstore --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null
    if (Get-AppxPackage -Name 'AppleInc.AppleDevices' -ErrorAction SilentlyContinue) { Ok 'instalado' }
    else { Fail 'não consegui instalar. Abra a Microsoft Store e instale "Dispositivos Apple".' }
}

# ---------------------------------------------------------------- 4. componente do iPhone
Step '4. Componente de comunicação com o iPhone'
$needPip = $true
if (Test-Path $VenvPy) {
    & $VenvPy -I -c "import pymobiledevice3" 2>$null
    if ($LASTEXITCODE -eq 0) { $needPip = $false; Ok 'já instalado' }
}
if ($needPip) {
    if (-not $py) { Fail 'precisa do Python (passo 2).' }
    else {
        New-Item -ItemType Directory -Force $Data | Out-Null
        if (-not (Test-Path $VenvPy)) {
            Info 'criando ambiente…'
            $a = $py.Pre + @('-m', 'venv', $Venv)
            & $py.Exe @a
        }
        Info "baixando $PyPkg…"
        & $VenvPy -m pip install --disable-pip-version-check -q $PyPkg
        & $VenvPy -I -c "import pymobiledevice3" 2>$null
        if ($LASTEXITCODE -eq 0) { Ok 'instalado' } else { Fail 'falhou ao instalar o componente.' }
    }
}

# ---------------------------------------------------------------- 5. janela do app (WebView2)
Step '5. Janela do app (WebView2)'
$wvKey = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$wvUser = 'HKCU:\Software\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
$hasRuntime = (Get-ItemProperty $wvKey -ErrorAction SilentlyContinue).pv -or (Get-ItemProperty $wvUser -ErrorAction SilentlyContinue).pv
if (-not $hasRuntime -and (Test-Winget)) {
    Info 'instalando o motor WebView2…'
    winget install -e --id Microsoft.EdgeWebView2Runtime --silent --accept-package-agreements --accept-source-agreements --disable-interactivity | Out-Null
    $hasRuntime = (Get-ItemProperty $wvKey -ErrorAction SilentlyContinue).pv -or (Get-ItemProperty $wvUser -ErrorAction SilentlyContinue).pv
}
$wvDir = Join-Path $Data 'webview2'
if (-not $hasRuntime) { Fail 'motor WebView2 ausente — rode de novo com internet para instalar.' }
elseif ((Test-Path "$wvDir\core\Microsoft.Web.WebView2.WinForms.dll") -and (Test-Path "$wvDir\net462\Microsoft.Web.WebView2.WinForms.dll")) { Ok 'já instalado' }
else {
    Info "baixando componentes da Microsoft ($WvPkg)…"
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ("wv2_" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force $tmp | Out-Null
    try {
        Invoke-WebRequest "https://www.nuget.org/api/v2/package/Microsoft.Web.WebView2/$WvPkg" -OutFile "$tmp\wv2.zip" -UseBasicParsing
        if ((Get-FileHash "$tmp\wv2.zip" -Algorithm SHA256).Hash -ne $WvSha) { throw 'o arquivo baixado não confere com o oficial (hash diferente)' }
        Expand-Archive "$tmp\wv2.zip" "$tmp\x" -Force
        $arch = if ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64') { 'arm64' } else { 'x64' }
        foreach ($pair in @(@('net462', 'lib\net462'), @('core', 'lib_manual\netcoreapp3.0'))) {
            $to = Join-Path $wvDir $pair[0]
            New-Item -ItemType Directory -Force $to | Out-Null
            Copy-Item "$tmp\x\$($pair[1])\Microsoft.Web.WebView2.Core.dll", "$tmp\x\$($pair[1])\Microsoft.Web.WebView2.WinForms.dll" $to -Force
            Copy-Item "$tmp\x\runtimes\win-$arch\native\WebView2Loader.dll" $to -Force
        }
        Get-ChildItem $wvDir -Recurse -File | Unblock-File
        Ok 'instalado'
    } catch { Fail "não consegui baixar o WebView2 ($($_.Exception.Message)) — rode de novo com internet." }
    finally { Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue }
}

# ---------------------------------------------------------------- 6. aplicativo (iPhoneBiblioteca.exe)
if (-not $SoDependencias) {
    Step '6. Aplicativo'
    # compila o .exe com o compilador do .NET Framework que já vem no Windows (nada é baixado)
    $csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    if (-not (Test-Path $csc)) { $csc = "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe" }
    $wv462 = Join-Path $Data 'webview2\net462'
    # fecha o app aberto e ESPERA ele sair de verdade (senão os arquivos continuam em uso)
    $running = @(Get-Process iPhoneBiblioteca -ErrorAction SilentlyContinue)
    if ($running) { Info 'fechando o app aberto…'; $running | Stop-Process -Force -ErrorAction SilentlyContinue; $running | Wait-Process -Timeout 10 -ErrorAction SilentlyContinue; Start-Sleep -Milliseconds 300 }
    function Copy-IfChanged($from, $to) {
        # só copia o que mudou; se o arquivo ainda estiver preso, tenta de novo por alguns segundos
        $sha = { param($p) [Convert]::ToBase64String([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($p))) }
        if ((Test-Path $to) -and (& $sha $from) -eq (& $sha $to)) { return }
        for ($i = 0; ; $i++) { try { Copy-Item $from $to -Force -ErrorAction Stop; return } catch { if ($i -ge 20) { throw }; Start-Sleep -Milliseconds 250 } }
    }
    try {
        foreach ($d in 'Microsoft.Web.WebView2.Core.dll', 'Microsoft.Web.WebView2.WinForms.dll', 'WebView2Loader.dll') {
            Copy-IfChanged (Join-Path $wv462 $d) (Join-Path $AppDir $d)
        }
        $out = & $csc /nologo /target:winexe /optimize+ "/out:$AppDir\iPhoneBiblioteca.exe" "/win32icon:$AppDir\app.ico" `
            /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll "/r:$AppDir\Microsoft.Web.WebView2.Core.dll" "/r:$AppDir\Microsoft.Web.WebView2.WinForms.dll" `
            "$AppDir\iPhoneBibliotecaApp.cs" 2>&1
        if ($LASTEXITCODE -ne 0) { throw ($out -join ' ') }
        Remove-Item "$AppDir\AppWindow.ps1" -ErrorAction SilentlyContinue   # janela antiga (versão 1.0.0)
        Ok "$AppDir\iPhoneBiblioteca.exe"
    } catch { Fail "não consegui montar o aplicativo: $($_.Exception.Message)" }
}

# ---------------------------------------------------------------- 7. atalhos
if (-not $SoDependencias) {
    Step '7. Atalhos'
    $ws = New-Object -ComObject WScript.Shell
    $targets = @(
        (Join-Path ([Environment]::GetFolderPath('Desktop')) 'iPhone Biblioteca.lnk'),
        (Join-Path ([Environment]::GetFolderPath('Programs')) 'iPhone Biblioteca.lnk')
    )
    foreach ($l in $targets) {
        $s = $ws.CreateShortcut($l)
        $s.TargetPath = "$AppDir\iPhoneBiblioteca.exe"
        $s.Arguments = ''
        $s.WorkingDirectory = $AppDir
        $s.IconLocation = "$AppDir\iPhoneBiblioteca.exe,0"
        $s.Description = 'Ver e copiar vídeos e arquivos do iPhone'
        $s.Save()
    }
    Ok 'Área de Trabalho e Menu Iniciar'
}

Write-Host ''
if ($Failed) {
    Write-Host '  Terminou com avisos (veja acima). A galeria de vídeos funciona mesmo assim;' -ForegroundColor Yellow
    Write-Host '  a aba Arquivos e o nome do iPhone precisam dos itens que falharam.' -ForegroundColor Yellow
    exit 2
}
Write-Host '  Tudo pronto!' -ForegroundColor Green
if (-not $SoDependencias) {
    Write-Host '  Conecte o iPhone, desbloqueie e, se pedir, toque em "Confiar".'
    Write-Host '  Abra pelo atalho "iPhone Biblioteca" na Área de Trabalho.'
}
exit 0