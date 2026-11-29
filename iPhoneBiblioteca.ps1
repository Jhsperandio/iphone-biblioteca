<#
  iPhone Biblioteca — lê o iPhone conectado por cabo e mostra fotos e vídeos
  como uma biblioteca (por data), em vez das pastas confusas que o Windows mostra.
  Copia o que você escolher para o PC, com barra de progresso.

  Uso:  instale com "Instalar iPhone Biblioteca.bat" e abra pelo atalho "iPhone Biblioteca"
#>
param(
    [int]$Porta = 8766,
    [string]$Pasta = (Join-Path ([Environment]::GetFolderPath('MyVideos')) 'iPhone'),
    [switch]$SemJanela,
    [int]$Pai = 0          # PID do iPhoneBiblioteca.exe: o serviço fecha junto com ele
)

$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
Add-Type -AssemblyName System.Web, System.Net.Http
# o C# é compilado uma vez e guardado (abrir fica bem mais rápido); recompila se o arquivo mudar
$cs = Join-Path $here 'IphoneShell.cs'
$binDir = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca\bin'
$csHash = [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([IO.File]::ReadAllBytes($cs))).Replace('-', '').Substring(0, 12)
$dll = Join-Path $binDir ('IphoneShell.{0}.{1}.dll' -f $PSVersionTable.PSEdition, $csHash)
if (-not (Test-Path $dll)) {
    New-Item -ItemType Directory -Force $binDir | Out-Null
    try { Add-Type -TypeDefinition (Get-Content $cs -Raw) -OutputAssembly $dll -OutputType Library } catch { }
}
if (Test-Path $dll) { Add-Type -Path $dll } else { Add-Type -TypeDefinition (Get-Content $cs -Raw) }

$cacheDir = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca\miniaturas'
New-Item -ItemType Directory -Force $cacheDir | Out-Null

$VideoExt = '.mov', '.mp4', '.m4v', '.hevc', '.3gp'
$PhotoExt = '.jpg', '.jpeg', '.heic', '.heif', '.png', '.gif', '.dng', '.webp', '.tif', '.tiff'

$S = @{
    Token   = $(  # chave aleatória desta execução (gerador criptográfico)
        $tb = [byte[]]::new(16); [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($tb)
        [BitConverter]::ToString($tb).Replace('-', '').ToLower())
    Dest    = $Pasta
    Organize = 'mes'      # mes | dia | nenhum
    Items   = @{}         # id -> objeto interno (com Pidl)
    Device  = $null
    Folders = @()
    Running = $true
    ScannedAt = $null
}

# ----------------------------------------------------------------------------- leitura do iPhone

function Find-Device {
    $sh = New-Object -ComObject Shell.Application
    $all = @($sh.NameSpace(17).Items())
    $dev = $all | Where-Object { $_.Name -match 'iPhone|iPad|iPod' } | Select-Object -First 1
    if (-not $dev) { $dev = $all | Where-Object { $_.Type -match 'Port[aá]til|Portable' } | Select-Object -First 1 }
    return $dev
}

function Get-Prop($item, $name) { try { $item.ExtendedProperty($name) } catch { $null } }

function Invoke-Scan {
    $S.Items = @{}; $S.Folders = @(); $S.Device = $null
    [IphoneBib.Shell]::ClearDeleted()
    $dev = Find-Device
    if (-not $dev) { return }
    $S.Device = $dev.Name
    $n = 0
    $folders = [System.Collections.Generic.List[object]]::new()

    $walk = {
        param($folder, [string]$rel, [int]$depth)
        $files = [System.Collections.Generic.List[object]]::new()
        foreach ($it in @($folder.Items())) {
            if ($it.IsFolder) {
                # o 1º nível é o "Internal Storage" — não entra no nome da pasta
                $sub = if ($depth -eq 0) { $null } elseif ($rel) { "$rel\$($it.Name)" } else { $it.Name }
                if ($depth -lt 5) { & $walk $it.GetFolder $sub ($depth + 1) }
                continue
            }
            $ext = [IO.Path]::GetExtension($it.Name).ToLower()
            $kind = if ($VideoExt -contains $ext) { 'video' } elseif ($PhotoExt -contains $ext) { 'foto' } else { $null }
            if (-not $kind) { continue }
            $date = Get-Prop $it 'System.DateCreated'
            if (-not $date) { $date = Get-Prop $it 'System.DateModified' }
            if (-not $date -or $date.Year -lt 1990) { $date = Get-Date }
            $size = [int64](Get-Prop $it 'System.Size')
            $script:n++
            $id = 'i' + $script:n
            $o = [pscustomobject]@{
                id = $id; name = $it.Name; folder = $rel; kind = $kind; size = $size
                date = $date.ToString('yyyy-MM-ddTHH:mm:ss'); ticks = $date.Ticks
                live = $false; copied = $false
                Pidl = [IphoneBib.Shell]::IdOf($it)
            }
            $files.Add($o)
            $S.Items[$id] = $o
        }
        # Live Photo: .MOV com o mesmo nome de uma foto da mesma pasta
        $photos = @{}
        foreach ($f in $files) { if ($f.kind -eq 'foto') { $photos[[IO.Path]::GetFileNameWithoutExtension($f.name).ToUpper()] = 1 } }
        foreach ($f in $files) { if ($f.kind -eq 'video' -and $photos.ContainsKey([IO.Path]::GetFileNameWithoutExtension($f.name).ToUpper())) { $f.live = $true } }
        if ($files.Count) {
            $folders.Add([pscustomobject]@{
                name = $rel; total = $files.Count
                videos = @($files | Where-Object { $_.kind -eq 'video' -and -not $_.live }).Count
                fotos  = @($files | Where-Object { $_.kind -eq 'foto' }).Count
            })
        }
    }
    $script:n = 0
    & $walk $dev.GetFolder $null 0
    $S.Folders = @($folders | Sort-Object name)
    $S.ScannedAt = Get-Date
}

# ----------------------------------------------------------------------------- destino

function Get-DestPath($o, [string]$dest = $S.Dest, [string]$org = $S.Organize) {
    $d = [datetime]::new($o.ticks)
    $sub = switch ($org) {
        'dia' { $d.ToString('yyyy-MM-dd') }
        'nenhum' { '' }
        default { $d.ToString('yyyy-MM') }
    }
    if ($sub) { Join-Path (Join-Path $dest $sub) $o.name } else { Join-Path $dest $o.name }
}

$PrevDir = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca\previa'
function Get-PrevPath($o) {
    $key = [BitConverter]::ToString([Security.Cryptography.SHA1]::Create().ComputeHash(
        [Text.Encoding]::UTF8.GetBytes("$($o.name)|$($o.size)|$($o.ticks)"))).Replace('-', '').Substring(0, 12)
    Join-Path $PrevDir "g_$key$([IO.Path]::GetExtension($o.name).ToLower())"
}

function ConvertTo-Jpeg([byte[]]$bmp) {
    Add-Type -AssemblyName System.Drawing
    $img = [Drawing.Image]::FromStream([IO.MemoryStream]::new($bmp))
    $enc = [Drawing.Imaging.ImageCodecInfo]::GetImageEncoders() | Where-Object MimeType -eq 'image/jpeg'
    $ps = [Drawing.Imaging.EncoderParameters]::new(1)
    $ps.Param[0] = [Drawing.Imaging.EncoderParameter]::new([Drawing.Imaging.Encoder]::Quality, [long]92)
    $out = [IO.MemoryStream]::new(); $img.Save($out, $enc, $ps); $img.Dispose()
    , $out.ToArray()
}

function Test-Copied($o) {
    $p = Get-DestPath $o
    if (Test-Path -LiteralPath $p) { return ((Get-Item -LiteralPath $p).Length -eq $o.size) }
    return $false
}

function Get-UniquePath([string]$p) {
    if (-not (Test-Path -LiteralPath $p)) { return $p }
    $dir = Split-Path $p; $stem = [IO.Path]::GetFileNameWithoutExtension($p); $ext = [IO.Path]::GetExtension($p)
    for ($i = 2; ; $i++) { $c = Join-Path $dir "$stem ($i)$ext"; if (-not (Test-Path -LiteralPath $c)) { return $c } }
}

# ----------------------------------------------------------------------------- HTTP

function Send-Bytes($ctx, [int]$code, [byte[]]$bytes, [string]$type, [string]$cache = 'no-store') {
    $r = $ctx.Response
    try {
        $r.StatusCode = $code; $r.ContentType = $type; $r.Headers['Cache-Control'] = $cache
        $r.ContentLength64 = $bytes.Length
        $r.OutputStream.Write($bytes, 0, $bytes.Length)
    } catch { } finally { try { $r.Close() } catch { try { $r.Abort() } catch { } } }
}
function Send-Json($ctx, $obj, [int]$code = 200) {
    $json = ConvertTo-Json -InputObject $obj -Depth 6 -Compress
    Send-Bytes $ctx $code ([Text.Encoding]::UTF8.GetBytes($json)) 'application/json; charset=utf-8'
}
function Read-Body($ctx) {
    $sr = [IO.StreamReader]::new($ctx.Request.InputStream, [Text.Encoding]::UTF8)
    $t = $sr.ReadToEnd(); $sr.Close()
    if ($t) { $t | ConvertFrom-Json } else { $null }
}

function Get-Library {
    $items = foreach ($o in $S.Items.Values) {
        if ([IphoneBib.Shell]::IsDeleted($o.id)) { continue }
        $o.copied = Test-Copied $o
        [pscustomobject]@{ id = $o.id; name = $o.name; folder = $o.folder; kind = $o.kind; size = $o.size; date = $o.date; live = $o.live; copied = $o.copied
            pcPath = $(if ($o.copied) { Get-DestPath $o } else { $null }) }
    }
    @{
        helperPort = $HelperPort
        connected = [bool]$S.Device
        device    = $S.Device
        folders   = @($S.Folders)
        items     = @($items | Sort-Object date -Descending)
        dest      = $S.Dest
        organize  = $S.Organize
    }
}

function Get-ItemKey($o) { "$($o.name)|$($o.size)|$($o.date)" }

# acha o item pelo id E confere a chave do arquivo (nome|tamanho|data). Os ids (i1, i2…) mudam quando o iPhone
# é lido de novo; se não conferir, procura pela chave. -Strict (apagar): sem chave conferida, não devolve nada.
function Resolve-Item([string]$id, [string]$key, [switch]$Strict) {
    $o = if ($id) { $S.Items[$id] } else { $null }
    if ($key) {
        if ($o -and (Get-ItemKey $o) -eq $key) { return $o }
        return ($S.Items.Values | Where-Object { (Get-ItemKey $_) -eq $key } | Select-Object -First 1)
    }
    if ($Strict) { return $null }
    return $o
}

function Test-AllowedPath([string]$p) {
    # só arquivos dentro do cache de prévia ou da pasta de destino (resolve "..", "." etc. antes de comparar)
    if (-not $p) { return $false }
    try { $full = [IO.Path]::GetFullPath($p) } catch { return $false }
    foreach ($root in @($PrevDir, $S.Dest)) {
        $r = [IO.Path]::GetFullPath($root).TrimEnd('\') + '\'
        if ($full.StartsWith($r, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

function Invoke-Helper($ctx) {
    # repassa /py/* para o ajudante em Python (nome/modelo e arquivos dos apps)
    $req = $ctx.Request
    if (-not $Helper -or $Helper.HasExited) {
        return Send-Json $ctx @{ connected = $false; helper = $false; apps = @(); items = @(); jobs = @()
            error = 'Componente de Arquivos não instalado. Rode "Instalar iPhone Biblioteca" de novo.' }
    }
    $target = "http://127.0.0.1:$HelperPort/" + $req.Url.AbsolutePath.Substring(4) + $req.Url.Query
    $msg = [Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::new($req.HttpMethod), $target)
    if ($req.HttpMethod -eq 'POST') {
        $ms = [IO.MemoryStream]::new(); $req.InputStream.CopyTo($ms)
        $msg.Content = [Net.Http.ByteArrayContent]::new($ms.ToArray())
        $msg.Content.Headers.ContentType = [Net.Http.Headers.MediaTypeHeaderValue]::new('application/json')
    }
    try {
        $resp = $Http.SendAsync($msg).GetAwaiter().GetResult()
        $bytes = $resp.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        $ct = "$($resp.Content.Headers.ContentType)"
        Send-Bytes $ctx ([int]$resp.StatusCode) $bytes $ct $(if ($ct -like 'image/*') { 'max-age=86400' } else { 'no-store' })
    } catch {
        Send-Json $ctx @{ connected = $false; helper = $true; apps = @(); items = @(); jobs = @(); error = 'O iPhone não respondeu. Desbloqueie e tente de novo.' }
    }
}

function Invoke-Route($ctx) {
    $req = $ctx.Request
    $path = $req.Url.AbsolutePath
    $q = [Web.HttpUtility]::ParseQueryString($req.Url.Query)

    # Segurança: outros sites abertos no navegador conseguem MANDAR pedidos para localhost (sem ler a resposta).
    # Toda ação exige a chave desta execução, que só a tela do app recebe. Ficam livres apenas leituras
    # inofensivas usadas por <img> e o sinal "tchau".
    $free = ($req.HttpMethod -eq 'GET' -and ($path -in '/', '/api/ping', '/api/miniatura', '/api/foto-hq', '/py/icon')) -or
            ($req.HttpMethod -eq 'POST' -and ($path -in '/api/tchau'))
    if (-not $free -and $req.Headers['X-IB-Token'] -ne $S.Token) {
        return Send-Json $ctx @{ ok = $false; erro = 'acesso negado' } 403
    }
    if ($path.StartsWith('/py/')) { return Invoke-Helper $ctx }

    switch ("$($req.HttpMethod) $path") {
        'GET /' {
            $html = [IO.File]::ReadAllText((Join-Path $here 'ui.html')).Replace('__TOKEN__', $S.Token)
            return Send-Bytes $ctx 200 ([Text.Encoding]::UTF8.GetBytes($html)) 'text/html; charset=utf-8'
        }
        'GET /api/biblioteca' {
            if ($q['atualizar'] -or -not $S.ScannedAt) { Invoke-Scan }
            return Send-Json $ctx (Get-Library)
        }
        'GET /api/miniatura' {
            $o = Resolve-Item $q['id'] $q['k']
            if (-not $o) { return Send-Bytes $ctx 404 @() 'text/plain' }
            $px = if ($q['grande']) { 900 } else { 320 }
            $key = [BitConverter]::ToString([Security.Cryptography.SHA1]::Create().ComputeHash(
                [Text.Encoding]::UTF8.GetBytes("$($o.name)|$($o.size)|$($o.ticks)|$px"))).Replace('-', '')
            $file = Join-Path $cacheDir "$key.bmp"
            if (-not (Test-Path $file)) {
                $b = $null
                try { $b = [IphoneBib.Shell]::Thumbnail($o.Pidl, $px, $true) } catch { }
                if (-not $b) { return Send-Bytes $ctx 404 @() 'text/plain' }
                [IO.File]::WriteAllBytes($file, $b)
            }
            return Send-Bytes $ctx 200 ([IO.File]::ReadAllBytes($file)) 'image/bmp' 'max-age=86400'
        }
        'POST /api/copiar' {
            # body: ids, [dest] (pasta escolhida: sem subpastas), [mover] (apaga do iPhone depois de conferir)
            $body = Read-Body $ctx
            $count = 0
            $dest0 = if ($body.dest) { [string]$body.dest } else { $S.Dest }
            $org = if ($body.dest) { 'nenhum' } else { $S.Organize }
            $mode = if ($body.mover) { 'move' } else { 'copy' }
            $ids = @($body.ids); $keys = @($body.keys)
            for ($n = 0; $n -lt $ids.Count; $n++) {
                $o = Resolve-Item $ids[$n] $(if ($n -lt $keys.Count) { $keys[$n] }); if (-not $o) { continue }
                $dest = Get-DestPath $o $dest0 $org
                $already = (Test-Path -LiteralPath $dest) -and ((Get-Item -LiteralPath $dest).Length -eq $o.size)
                if ($already -and $mode -eq 'copy') { [IphoneBib.Shell]::MarkSkipped($o.id, $o.name, $dest, $o.size); continue }
                if ($already -and $mode -eq 'move') { [IphoneBib.Shell]::Enqueue($o.id, $o.name, $o.Pidl, $dest, $o.size, $o.ticks, 'delete'); $count++; continue }
                [IphoneBib.Shell]::Enqueue($o.id, $o.name, $o.Pidl, (Get-UniquePath $dest), $o.size, $o.ticks, $mode)
                $count++
            }
            return Send-Json $ctx @{ ok = $true; enfileirados = $count }
        }
        'POST /api/apagar' {
            $body = Read-Body $ctx
            # só apaga o arquivo cuja chave (nome|tamanho|data) confere — nunca "o item na posição N"
            $ids = @($body.ids); $keys = @($body.keys)
            for ($n = 0; $n -lt $ids.Count; $n++) {
                $o = Resolve-Item $ids[$n] $(if ($n -lt $keys.Count) { $keys[$n] }) -Strict; if (-not $o) { continue }
                [IphoneBib.Shell]::Enqueue($o.id, $o.name, $o.Pidl, '', $o.size, 0, 'delete')
            }
            return Send-Json $ctx @{ ok = $true }
        }
        'POST /api/previa' {
            # copia o original para o cache (escondido) e devolve o progresso; quando pronto, a página toca do cache
            $body = Read-Body $ctx
            $o = Resolve-Item ([string]$body.id) $body.key
            if (-not $o) { return Send-Json $ctx @{ ok = $false; erro = 'Item não encontrado.' } }
            $p = Get-PrevPath $o
            $file = Split-Path $p -Leaf
            if ((Test-Path -LiteralPath $p) -and (Get-Item -LiteralPath $p).Length -eq $o.size) {
                return Send-Json $ctx @{ ok = $true; ready = $true; f = $file; copied = $o.size; total = $o.size }
            }
            $jid = "prev:$file"   # por arquivo, não pela posição na lista
            $st = [IphoneBib.Shell]::Get($jid)
            if (-not $st -or $st.State -in 'erro', 'cancelado', 'pronto') {
                New-Item -ItemType Directory -Force $PrevDir | Out-Null
                [IphoneBib.Shell]::Enqueue($jid, $o.name, $o.Pidl, $p, $o.size, 0, 'preview')
                $st = [IphoneBib.Shell]::Get($jid)
            }
            return Send-Json $ctx @{ ok = ($st.State -ne 'erro'); ready = $false; copied = $st.Copied; total = $o.size; erro = $st.Error }
        }
        'GET /api/foto-hq' {
            # foto em alta (HEIC incluso) a partir do original no cache, decodificada pelos codecs do Windows
            $o = Resolve-Item $q['id'] $q['k']
            if (-not $o) { return Send-Bytes $ctx 404 @() 'text/plain' }
            $p = Get-PrevPath $o
            if (-not (Test-Path -LiteralPath $p)) { return Send-Bytes $ctx 404 @() 'text/plain' }
            $jpg = "$p.hq.jpg"
            if (-not (Test-Path -LiteralPath $jpg)) {
                $b = [IphoneBib.Shell]::ImageOfFile($p, 2560)
                if (-not $b) { return Send-Bytes $ctx 404 @() 'text/plain' }
                [IO.File]::WriteAllBytes($jpg, (ConvertTo-Jpeg $b))
            }
            return Send-Bytes $ctx 200 ([IO.File]::ReadAllBytes($jpg)) 'image/jpeg' 'max-age=86400'
        }
        'POST /api/abrir-arquivo' {
            # abre no programa padrão do Windows (só arquivos do cache de prévia ou da pasta de destino)
            $body = Read-Body $ctx; $p = [string]$body.path
            if ($p -and -not [IO.Path]::IsPathRooted($p)) { $p = Join-Path $PrevDir (Split-Path $p -Leaf) }
            $okDir = Test-AllowedPath $p
            if ($okDir -and (Test-Path -LiteralPath $p -PathType Leaf)) { Start-Process -FilePath ([IO.Path]::GetFullPath($p)) }
            return Send-Json $ctx @{ ok = [bool]$okDir }
        }
        'POST /api/escolher' {
            # só escolhe uma pasta (para "Exportar para…"), sem mudar a pasta padrão
            Add-Type -AssemblyName System.Windows.Forms
            $dlg = [Windows.Forms.FolderBrowserDialog]::new()
            $dlg.Description = 'Exportar para qual pasta?'
            $dlg.SelectedPath = $S.Dest
            $dlg.ShowNewFolderButton = $true
            $owner = [Windows.Forms.Form]@{ TopMost = $true; ShowInTaskbar = $false; Opacity = 0 }
            $owner.Show(); $owner.Activate()
            $res = $dlg.ShowDialog($owner); $owner.Close()
            return Send-Json $ctx @{ ok = ($res -eq 'OK'); path = $(if ($res -eq 'OK') { $dlg.SelectedPath } else { $null }) }
        }
        'GET /api/transferencias' {
            return Send-Json $ctx @{ jobs = @([IphoneBib.Shell]::Snapshot() | Where-Object { $_.Mode -ne 'preview' }) }
        }
        'POST /api/cancelar' { [IphoneBib.Shell]::Cancel(); return Send-Json $ctx @{ ok = $true } }
        'POST /api/limpar' { [IphoneBib.Shell]::ClearFinished(); return Send-Json $ctx @{ ok = $true } }
        'POST /api/config' {
            $body = Read-Body $ctx
            if ($body.organize -in 'mes', 'dia', 'nenhum') { $S.Organize = $body.organize }
            if ($body.dest) { $S.Dest = [string]$body.dest }
            return Send-Json $ctx @{ ok = $true; dest = $S.Dest; organize = $S.Organize }
        }
        'POST /api/escolher-pasta' {
            Add-Type -AssemblyName System.Windows.Forms
            $dlg = [Windows.Forms.FolderBrowserDialog]::new()
            $dlg.Description = 'Onde salvar os arquivos do iPhone?'
            $dlg.SelectedPath = $S.Dest
            $dlg.ShowNewFolderButton = $true
            $owner = [Windows.Forms.Form]@{ TopMost = $true; ShowInTaskbar = $false; Opacity = 0 }
            $owner.Show(); $owner.Activate()
            $res = $dlg.ShowDialog($owner); $owner.Close()
            if ($res -eq 'OK') { $S.Dest = $dlg.SelectedPath }
            return Send-Json $ctx @{ ok = ($res -eq 'OK'); dest = $S.Dest }
        }
        'POST /api/abrir-pasta' {
            New-Item -ItemType Directory -Force $S.Dest | Out-Null
            Start-Process explorer.exe $S.Dest
            return Send-Json $ctx @{ ok = $true }
        }
        'POST /api/mostrar' {
            $p = $q['caminho']
            if ((Test-AllowedPath $p) -and (Test-Path -LiteralPath $p -PathType Leaf)) {
                Start-Process explorer.exe "/select,`"$([IO.Path]::GetFullPath($p))`""
            }
            return Send-Json $ctx @{ ok = $true }
        }
        'POST /api/sair' {
            $S.Running = $false
            return Send-Json $ctx @{ ok = $true }
        }
        'GET /api/fixados' {
            # tela inicial: pastas fixadas (guardadas no PC, valem para todas as aberturas)
            $pf = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca\fixados.json'
            $list = $null
            if (Test-Path $pf) { try { $list = @((Get-Content $pf -Raw -Encoding UTF8 | ConvertFrom-Json).pins) } catch { } }
            if ($null -eq $list) {
                $list = @(
                    @{ type = 'galeria'; kind = 'video'; label = 'Vídeos' },
                    @{ type = 'galeria'; kind = 'foto'; label = 'Fotos' },
                    @{ type = 'pc'; path = $S.Dest; label = 'Salvos no PC' })
            }
            return Send-Json $ctx @{ pins = @($list) }
        }
        'POST /api/fixados' {
            $body = Read-Body $ctx
            $pf = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca\fixados.json'
            New-Item -ItemType Directory -Force (Split-Path $pf) | Out-Null
            $json = ConvertTo-Json -InputObject @{ pins = @($body.pins) } -Depth 5
            [IO.File]::WriteAllText($pf, $json, [Text.UTF8Encoding]::new($false))
            return Send-Json $ctx @{ ok = $true }
        }
        'POST /api/abrir-local' {
            # abre uma pasta do PC no Explorador (cartão "pasta do PC" da tela inicial)
            $body = Read-Body $ctx; $p = [string]$body.path
            if ($p -and (Test-Path -LiteralPath $p -PathType Container)) { Start-Process explorer.exe "`"$([IO.Path]::GetFullPath($p))`"" }
            elseif ($p -eq $S.Dest) { New-Item -ItemType Directory -Force $S.Dest | Out-Null; Start-Process explorer.exe "`"$($S.Dest)`"" }
            return Send-Json $ctx @{ ok = $true }
        }
        'GET /api/ping' { return Send-Json $ctx @{ app = 'iPhoneBiblioteca' } }
        'POST /api/tchau' { $S.ByeAt = Get-Date; return Send-Json $ctx @{ ok = $true } }
        default { return Send-Bytes $ctx 404 ([Text.Encoding]::UTF8.GetBytes('Não encontrado')) 'text/plain' }
    }
}

# ----------------------------------------------------------------------------- main

function Start-Hidden([string]$exe, [string]$argLine) {
    # processo sem nenhuma janela de console
    $psi = [Diagnostics.ProcessStartInfo]::new($exe, $argLine)
    $psi.UseShellExecute = $false; $psi.CreateNoWindow = $true
    [Diagnostics.Process]::Start($psi)
}

function Test-Busy {
    if (@([IphoneBib.Shell]::Snapshot() | Where-Object { $_.Mode -ne 'preview' -and $_.State -in 'na fila', 'copiando', 'apagando' }).Count) { return $true }
    if ($Helper -and -not $Helper.HasExited) {
        try {
            $j = $Http.GetStringAsync("http://127.0.0.1:$HelperPort/jobs").GetAwaiter().GetResult() | ConvertFrom-Json
            if (@($j.jobs | Where-Object { $_.State -in 'na fila', 'copiando', 'apagando' }).Count) { return $true }
        } catch { }
    }
    return $false
}


# falta alguma dependência? instala antes (janela visível com o progresso). Só confere arquivos: é instantâneo.
$HelperPy = Join-Path $env:LOCALAPPDATA 'iPhoneBiblioteca\venv\Scripts\python.exe'
$installer = Join-Path $here 'Instalar.ps1'
if ((Test-Path $installer) -and -not (Test-Path $HelperPy)) {
    Start-Process (Get-Process -Id $PID).Path -ArgumentList '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command',
        "& '$installer' -SoDependencias; Write-Host ''; Write-Host '  Abrindo o app…'; Start-Sleep 2" -Wait
}

$listener = $null
foreach ($p in $Porta..($Porta + 20)) {
    try {
        $l = [Net.HttpListener]::new(); $l.Prefixes.Add("http://localhost:$p/"); $l.Start()
        $listener = $l; $Porta = $p; break
    } catch {
        # porta ocupada: se for o próprio app já rodando, devolve o endereço dele (o .exe lê esta linha) e sai.
        # (perguntar só a uma porta ocupada é instantâneo; numa porta livre o Windows demora ~1 s para recusar)
        try {
            $r = Invoke-RestMethod "http://localhost:$p/api/ping" -TimeoutSec 2
            if ($r.app -eq 'iPhoneBiblioteca') { Write-Host "  Endereço:     http://localhost:$p/"; exit 0 }
        } catch { }
    }
}
if (-not $listener) { Write-Host 'Não consegui abrir uma porta local.' -ForegroundColor Red; exit 1 }

# ajudante em Python (instalado pelo Instalar.ps1)
$Http = [Net.Http.HttpClient]::new(); $Http.Timeout = [TimeSpan]::FromSeconds(90)
$Http.DefaultRequestHeaders.Add('X-IB-Token', $S.Token)   # o ajudante só aceita chamadas com a chave
$Helper = $null; $HelperPort = 0
if (Test-Path $HelperPy) {
    $tl = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0); $tl.Start(); $HelperPort = $tl.LocalEndpoint.Port; $tl.Stop()
    $Helper = Start-Hidden $HelperPy "-I `"$(Join-Path $here 'iphone_helper.py')`" $HelperPort $PID $($S.Token)"
}

$url = "http://localhost:$Porta/"
Write-Host ''
Write-Host '  iPhone Biblioteca está aberto' -ForegroundColor Cyan
Write-Host "  Endereço:     $url"
Write-Host "  Salvando em:  $($S.Dest)"
Write-Host ''
[Console]::Out.Flush()

# quando sai: a janela do app (iPhoneBiblioteca.exe, -Pai) fechou e não há cópia em andamento.
# Sem -Pai (rodando à mão), sai quando a página some (sem sinal) por um tempo.
$S.LastSeen = Get-Date; $S.ByeAt = $null
function Test-ShouldExit {
    if ($Pai) { return (-not (Get-Process -Id $Pai -ErrorAction SilentlyContinue) -and -not (Test-Busy)) }
    if ($SemJanela) { return $false }
    $now = Get-Date
    $gone = ($S.ByeAt -and $S.LastSeen -le $S.ByeAt -and ($now - $S.ByeAt).TotalSeconds -gt 10) -or
            (($now - $S.LastSeen).TotalSeconds -gt 180)
    return ($gone -and -not (Test-Busy))
}

try {
    while ($S.Running) {
        $task = $listener.GetContextAsync()
        $ticks = 0
        while (-not $task.Wait(300)) {
            if (-not $S.Running) { break }
            if ((++$ticks % 10) -eq 0 -and (Test-ShouldExit)) { $S.Running = $false; break }
        }
        if (-not $task.IsCompleted) { break }
        $ctx = $task.Result
        if ($ctx.Request.Url.AbsolutePath -ne '/api/tchau') { $S.LastSeen = Get-Date }
        try { Invoke-Route $ctx }
        catch {
            Write-Host "  erro: $($_.Exception.Message)" -ForegroundColor Yellow
            try { Send-Json $ctx @{ ok = $false; erro = $_.Exception.Message } 500 } catch { }
        }
    }
} finally {
    $listener.Stop(); $listener.Close()
    if ($Helper -and -not $Helper.HasExited) { try { Stop-Process -Id $Helper.Id -Force } catch { } }
    Remove-Item -Recurse -Force $PrevDir -ErrorAction SilentlyContinue   # cache da prévia
    Write-Host '  Encerrado.'
}