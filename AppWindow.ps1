<#
  Janela do iPhone Biblioteca: janela de app do Windows (WinForms + WebView2) sem moldura,
  com barra de título própria no estilo Apple (botões vermelho/amarelo/verde desenhados na página).
  A página conversa com a janela por mensagens: arrastar, redimensionar, minimizar, maximizar, fechar.
  Fechar a janela fecha o app.
#>
param([Parameter(Mandatory)][string]$Url)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$Data = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca'
$flavor = if ($PSVersionTable.PSEdition -eq 'Core') { 'core' } else { 'net462' }
$lib = Join-Path $Data "webview2\$flavor"

Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type -Path (Join-Path $lib 'Microsoft.Web.WebView2.Core.dll')
Add-Type -Path (Join-Path $lib 'Microsoft.Web.WebView2.WinForms.dll')
Add-Type -Namespace IphoneBib -Name Win -MemberDefinition @'
[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
[StructLayout(LayoutKind.Sequential)] public struct MARGINS { public int l, r, t, b; }
[DllImport("dwmapi.dll")] public static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref MARGINS m);
[DllImport("shell32.dll", CharSet = CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);
[DllImport("user32.dll")] public static extern bool ReleaseCapture();
[DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
[DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr h, int i);
[DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr h, int i, int v);
'@

# agrupa na barra de tarefas como um app próprio (não como "PowerShell")
[void][IphoneBib.Win]::SetCurrentProcessExplicitAppUserModelID('iPhoneBiblioteca.App')
[Windows.Forms.Application]::EnableVisualStyles()

$bg = [Drawing.Color]::FromArgb(255, 0x1c, 0x1c, 0x1e)
$form = [Windows.Forms.Form]::new()
$form.Text = 'iPhone Biblioteca'
$form.BackColor = $bg
$form.FormBorderStyle = 'None'
$form.StartPosition = 'CenterScreen'
$form.Size = [Drawing.Size]::new(1120, 800)
$form.MinimumSize = [Drawing.Size]::new(720, 520)
$ico = Join-Path $here 'app.ico'
if (Test-Path $ico) { $form.Icon = [Drawing.Icon]::new($ico) }

$form.Add_HandleCreated({
    $h = $form.Handle
    # WS_MINIMIZEBOX/MAXIMIZEBOX: minimizar clicando no ícone da barra de tarefas
    $style = [IphoneBib.Win]::GetWindowLong($h, -16)
    [void][IphoneBib.Win]::SetWindowLong($h, -16, ($style -bor 0x00020000 -bor 0x00010000))
    $v = 1; [void][IphoneBib.Win]::DwmSetWindowAttribute($h, 20, [ref]$v, 4)   # modo escuro
    $v = 2; [void][IphoneBib.Win]::DwmSetWindowAttribute($h, 33, [ref]$v, 4)   # cantos arredondados (Windows 11)
    $m = [IphoneBib.Win+MARGINS]::new(); $m.t = 1
    [void][IphoneBib.Win]::DwmExtendFrameIntoClientArea($h, [ref]$m)            # sombra da janela
})

# maximizar sem cobrir a barra de tarefas
function Set-Max {
    if ($form.WindowState -eq 'Maximized') { $form.WindowState = 'Normal' }
    else { $form.MaximizedBounds = [Windows.Forms.Screen]::FromControl($form).WorkingArea; $form.WindowState = 'Maximized' }
}

$wv = [Microsoft.Web.WebView2.WinForms.WebView2]::new()
$wv.Dock = 'Fill'
$wv.DefaultBackgroundColor = $bg
$props = [Microsoft.Web.WebView2.WinForms.CoreWebView2CreationProperties]::new()
$props.UserDataFolder = Join-Path $Data 'janela'
$wv.CreationProperties = $props

$HT = @{ n = 12; s = 15; w = 10; e = 11; nw = 13; ne = 14; sw = 16; se = 17 }
$wv.Add_CoreWebView2InitializationCompleted({
    param($s, $e)
    if (-not $e.IsSuccess) {
        [Windows.Forms.MessageBox]::Show("Não consegui abrir a janela do app.`n$($e.InitializationException.Message)", 'iPhone Biblioteca') | Out-Null
        $form.Close(); return
    }
    $st = $wv.CoreWebView2.Settings
    $st.AreDefaultContextMenusEnabled = $false
    $st.AreDevToolsEnabled = $false
    $st.IsStatusBarEnabled = $false
    $st.IsZoomControlEnabled = $false
    $st.AreBrowserAcceleratorKeysEnabled = $false
    $st.IsPasswordAutosaveEnabled = $false
    $st.IsGeneralAutofillEnabled = $false
    $wv.CoreWebView2.Add_NewWindowRequested({ param($s2, $a) $a.Handled = $true })
    $wv.CoreWebView2.Add_WebMessageReceived({
        param($s2, $a)
        $msg = $a.TryGetWebMessageAsString()
        switch -Regex ($msg) {
            '^drag$'   { [void][IphoneBib.Win]::ReleaseCapture(); [void][IphoneBib.Win]::SendMessage($form.Handle, 0xA1, [IntPtr]2, [IntPtr]::Zero) }
            '^resize:(\w+)$' {
                [void][IphoneBib.Win]::ReleaseCapture()
                [void][IphoneBib.Win]::SendMessage($form.Handle, 0xA1, [IntPtr]$HT[$Matches[1]], [IntPtr]::Zero)
            }
            '^close$'  { $form.Close() }
            '^min$'    { $form.WindowState = 'Minimized' }
            '^max$'    { Set-Max }
        }
    })
})
$form.Add_Resize({
    if ($wv.CoreWebView2) { $wv.CoreWebView2.PostWebMessageAsString($(if ($form.WindowState -eq 'Maximized') { 'maximized' } else { 'normal' })) }
})
$form.Controls.Add($wv)
$wv.Source = [Uri]$Url

[Windows.Forms.Application]::Run($form)
