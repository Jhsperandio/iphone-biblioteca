<#
  Checagens do projeto (rodar antes de cada commit):
  - sintaxe de todos os .ps1 (PowerShell 7 e Windows PowerShell 5.1)
  - compilação do IphoneShell.cs (Add-Type)
  - sintaxe do iphone_helper.py
  - sintaxe do JavaScript do ui.html (node --check)
#>
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$fail = 0
function Ok($t) { Write-Host "  ok    $t" -ForegroundColor Green }
function Bad($t) { Write-Host "  FALHA $t" -ForegroundColor Red; $script:fail++ }

foreach ($f in Get-ChildItem $root -Filter *.ps1) {
    $e = $null; [void][Management.Automation.Language.Parser]::ParseFile($f.FullName, [ref]$null, [ref]$e)
    if ($e.Count) { Bad "$($f.Name): $($e[0].Message) (linha $($e[0].Extent.StartLineNumber))" } else { Ok "$($f.Name) (pwsh)" }
    if (Get-Command powershell.exe -ErrorAction SilentlyContinue) {
        $n = powershell.exe -NoProfile -Command "`$e=`$null; [void][Management.Automation.Language.Parser]::ParseFile('$($f.FullName)',[ref]`$null,[ref]`$e); `$e.Count"
        if ([int]$n) { Bad "$($f.Name): erro de sintaxe no Windows PowerShell 5.1" } else { Ok "$($f.Name) (PowerShell 5.1)" }
    }
}

try { Add-Type -TypeDefinition (Get-Content (Join-Path $root 'IphoneShell.cs') -Raw) -ErrorAction Stop; Ok 'IphoneShell.cs compila' }
catch { Bad "IphoneShell.cs: $($_.Exception.Message)" }

$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$wv = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca\webview2\net462'
if ((Test-Path $csc) -and (Test-Path "$wv\Microsoft.Web.WebView2.WinForms.dll")) {
    $exe = Join-Path ([IO.Path]::GetTempPath()) 'iphonebib_check.exe'
    $o = & $csc /nologo /target:winexe "/out:$exe" "/win32icon:$(Join-Path $root 'app.ico')" /r:System.Windows.Forms.dll /r:System.Drawing.dll /r:System.Web.Extensions.dll `
        "/r:$wv\Microsoft.Web.WebView2.Core.dll" "/r:$wv\Microsoft.Web.WebView2.WinForms.dll" (Join-Path $root 'iPhoneBibliotecaApp.cs') 2>&1
    if ($LASTEXITCODE) { Bad "iPhoneBibliotecaApp.cs: $($o -join ' ')" } else { Ok 'iPhoneBibliotecaApp.cs compila (.exe)' }
    Remove-Item $exe -ErrorAction SilentlyContinue
} else { Write-Host '  aviso  csc/WebView2 ausentes: iPhoneBibliotecaApp.cs não verificado' -ForegroundColor Yellow }

try { & (Join-Path $root 'build.ps1') | Out-Null; Ok 'Setup.cs compila (instalador)' }
catch { Bad "instalador: $($_.Exception.Message)" }

$py = @("$env:LOCALAPPDATA\iPhoneBiblioteca\venv\Scripts\python.exe", (Get-Command python -ErrorAction SilentlyContinue).Source) | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if ($py) {
    $src = Join-Path $root 'iphone_helper.py'
    & $py -I -c "import ast,sys; ast.parse(open(sys.argv[1],encoding='utf-8').read())" $src
    if ($LASTEXITCODE) { Bad 'iphone_helper.py: erro de sintaxe' } else { Ok 'iphone_helper.py' }
} else { Bad 'Python não encontrado' }

if (Get-Command node -ErrorAction SilentlyContinue) {
    $html = [IO.File]::ReadAllText((Join-Path $root 'ui.html'))
    $js = [regex]::Match($html, '(?s)<script>(.*)</script>').Groups[1].Value
    $tmp = Join-Path ([IO.Path]::GetTempPath()) 'iphonebib_ui_check.js'
    [IO.File]::WriteAllText($tmp, $js)
    node --check $tmp 2>&1 | Out-Host
    if ($LASTEXITCODE) { Bad 'ui.html: erro no JavaScript' } else { Ok 'ui.html (JavaScript)' }
    Remove-Item $tmp -ErrorAction SilentlyContinue
} else { Write-Host '  aviso  node não encontrado: JavaScript do ui.html não verificado' -ForegroundColor Yellow }

if ($fail) { Write-Host "`n  $fail falha(s)" -ForegroundColor Red; exit 1 }
Write-Host "`n  tudo ok" -ForegroundColor Green
exit 0
