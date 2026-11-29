"""
Ajudante do iPhone Biblioteca: fala com o iPhone pelo serviço da Apple (app "Dispositivos Apple")
para ler o nome/modelo do aparelho e os arquivos dos apps que aparecem em "No meu iPhone"
(ex.: pasta da Blackmagic Cam com Media, LUT e Presets).

Roda só em 127.0.0.1; o iPhoneBiblioteca.ps1 inicia este processo e repassa as chamadas /py/*.
"""
import asyncio
import json
import os
import sys
import threading
import time
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlparse

from pymobiledevice3.irecv_devices import IRECV_DEVICES
from pymobiledevice3.lockdown import create_using_usbmux
from pymobiledevice3.services.house_arrest import HouseArrestService
from pymobiledevice3.services.installation_proxy import InstallationProxyService
from pymobiledevice3.services.springboard import SpringBoardServicesService

MODELS = {d.product_type: d.display_name for d in IRECV_DEVICES}
TOKEN = ""  # chave da execução, recebida do app principal (argv[3])
CHUNK = 1 << 20
ICON_CACHE = Path(os.environ.get("LOCALAPPDATA", ".")) / "iPhoneBiblioteca" / "icones"
ICON_CACHE.mkdir(parents=True, exist_ok=True)

LOOP = asyncio.new_event_loop()
threading.Thread(target=LOOP.run_forever, daemon=True).start()


def run(coro, timeout=60):
    return asyncio.run_coroutine_threadsafe(coro, LOOP).result(timeout)


# ----------------------------------------------------------------------------- conexão

_ld = None
_ld_lock = asyncio.Lock()


async def lockdown(fresh=False):
    global _ld
    async with _ld_lock:
        if _ld is None or fresh:
            if _ld is not None:
                try:
                    await _ld.close()
                except Exception:
                    pass
            _ld = await create_using_usbmux()
        return _ld


async def with_retry(fn):
    try:
        return await fn(await lockdown())
    except Exception:
        return await fn(await lockdown(fresh=True))


def human_err(e: Exception) -> str:
    s = f"{type(e).__name__}: {e}"
    if "NoDeviceConnected" in s or "ConnectionRefused" in s or "usbmux" in s.lower():
        return "iPhone não encontrado pelo serviço da Apple. Confira o cabo e se o app Dispositivos Apple está instalado."
    if "PasswordProtected" in s or "Pairing" in s or "NotPaired" in s:
        return "Desbloqueie o iPhone e toque em Confiar."
    return s[:200]


# ----------------------------------------------------------------------------- consultas

async def info():
    async def f(ld):
        v = await ld.get_value()
        du = {}
        try:
            du = await ld.get_value("com.apple.disk_usage") or {}
        except Exception:
            pass
        pt = v.get("ProductType", "")
        return {
            "connected": True,
            "name": v.get("DeviceName", "iPhone"),
            "model": MODELS.get(pt, pt or "iPhone"),
            "productType": pt,
            "ios": v.get("ProductVersion", ""),
            "serial": v.get("SerialNumber", ""),
            "capacity": du.get("TotalDiskCapacity"),
            "free": du.get("AmountDataAvailable"),
        }
    return await with_retry(f)


async def apps():
    async def f(ld):
        ip = InstallationProxyService(ld)
        try:
            all_apps = await ip.get_apps(application_type="User")
        finally:
            await ip.close()
        out = []
        for b, a in all_apps.items():
            if not a.get("UIFileSharingEnabled"):
                continue
            out.append({"bundle": b, "name": (a.get("CFBundleDisplayName") or a.get("CFBundleName") or b).strip("‎")})
        return sorted(out, key=lambda x: x["name"].lower())
    return await with_retry(f)


async def icon(bundle):
    p = ICON_CACHE / f"{bundle}.png"
    if p.exists():
        return p.read_bytes()

    async def f(ld):
        sb = SpringBoardServicesService(ld)
        try:
            return await sb.get_icon_pngdata(bundle)
        finally:
            await sb.close()
    data = await with_retry(f)
    if data:
        p.write_bytes(data)
    return data


def doc_path(path: str) -> str:
    parts = [x for x in (path or "").replace("\\", "/").split("/") if x and x not in (".", "..")]
    return "/Documents/" + "/".join(parts) if parts else "/Documents"


async def ls(bundle, path):
    async def f(ld):
        ha = await HouseArrestService.create(ld, bundle, documents_only=True)
        try:
            base = doc_path(path)
            items = []
            for name in await ha.listdir(base):
                if name in (".", "..") or name.startswith("."):
                    continue
                try:
                    st = await ha.stat(f"{base}/{name}")
                except Exception:
                    continue
                is_dir = st.get("st_ifmt") == "S_IFDIR"
                mt = st.get("st_mtime")
                items.append({
                    "name": name, "dir": is_dir, "size": 0 if is_dir else st.get("st_size", 0),
                    "mtime": mt.isoformat(timespec="seconds") if isinstance(mt, datetime) else None,
                })
            items.sort(key=lambda x: (not x["dir"], x["name"].lower()))
            return items
        finally:
            await ha.close()
    return await with_retry(f)


# ----------------------------------------------------------------------------- cópias

JOBS = {}       # id -> dict
ORDER = []
JLOCK = threading.Lock()
CANCEL = threading.Event()
QUEUE: "asyncio.Queue | None" = None
_seq = 0


def new_job(name, dest, total=0, state="na fila"):
    global _seq
    _seq += 1
    jid = f"a{_seq}"
    with JLOCK:
        JOBS[jid] = {"Id": jid, "Name": name, "Dest": dest, "State": state, "Copied": 0, "Total": total, "Error": None}
        ORDER.append(jid)
    return jid


def upd(jid, **kw):
    with JLOCK:
        JOBS[jid].update(kw)


def unique(p: Path) -> Path:
    if not p.exists():
        return p
    i = 2
    while True:
        c = p.with_name(f"{p.stem} ({i}){p.suffix}")
        if not c.exists():
            return c
        i += 1


async def expand(ha, base, rel, out):
    """Lista recursivamente (arquivos de uma pasta escolhida)."""
    st = await ha.stat(f"{base}/{rel}" if rel else base)
    if st.get("st_ifmt") == "S_IFDIR":
        for n in await ha.listdir(f"{base}/{rel}" if rel else base):
            if n in (".", "..") or n.startswith("."):
                continue
            await expand(ha, base, f"{rel}/{n}" if rel else n, out)
    else:
        mt = st.get("st_mtime")
        out.append((rel, st.get("st_size", 0), mt.timestamp() if isinstance(mt, datetime) else None))


async def pull(ha, remote, local: Path, size, on_progress, cancel=None):
    """Copia um arquivo do iPhone para o PC (via .part), conferindo o tamanho."""
    local.parent.mkdir(parents=True, exist_ok=True)
    part = local.with_name(local.name + ".part")
    try:
        h = await ha.fopen(remote, "r")
        try:
            with open(part, "wb") as fh:
                done = 0
                while done < size:
                    if cancel is not None and cancel.is_set():
                        raise asyncio.CancelledError()
                    data = await ha.fread(h, min(CHUNK, size - done))
                    if not data:
                        break
                    fh.write(data)
                    done += len(data)
                    on_progress(done)
        finally:
            await ha.fclose(h)
        if done != size:
            raise IOError(f"cópia incompleta ({done} de {size} bytes)")
        os.replace(part, local)
    except BaseException:
        part.unlink(missing_ok=True)
        raise


async def worker():
    global QUEUE
    QUEUE = asyncio.Queue()
    while True:
        op, bundle, app_name, path, dest_root = await QUEUE.get()
        CANCEL.clear()
        leaf = path.strip("/").split("/")[-1]
        try:
            ld = await lockdown()
            ha = await HouseArrestService.create(ld, bundle, documents_only=True)
        except Exception as e:
            jid = new_job(leaf, "", state="erro")
            upd(jid, Error=human_err(e))
            continue
        try:
            parent = "/".join(path.strip("/").split("/")[:-1])
            base = doc_path(parent)

            if op == "delete":
                jid = new_job(leaf, "", state="apagando")
                try:
                    await ha.rm(f"{base}/{leaf}", force=True)
                    upd(jid, State="apagado do iPhone")
                except Exception as e:
                    upd(jid, State="erro", Error=human_err(e))
                continue

            files = []
            await expand(ha, base, leaf, files)
            jobs, all_ok = [], True
            for rel, size, mt in files:
                local = Path(dest_root) / (app_name if op != "export-flat" else "") / (Path(parent) if op != "export-flat" else Path()) / Path(rel)
                if local.exists() and local.stat().st_size == size:
                    jid = new_job(Path(rel).name, str(local), size, "já existia")
                    upd(jid, Copied=size)
                    continue
                jobs.append((new_job(Path(rel).name, str(local), size), rel, size, mt, local))
            for jid, rel, size, mt, local in jobs:
                if CANCEL.is_set():
                    upd(jid, State="cancelado"); all_ok = False
                    continue
                upd(jid, State="copiando")
                local = unique(local)
                try:
                    await pull(ha, f"{base}/{rel}", local, size, lambda d, j=jid: upd(j, Copied=d), CANCEL)
                    if mt:
                        os.utime(local, (mt, mt))
                    upd(jid, State="copiado", Dest=str(local))
                except asyncio.CancelledError:
                    upd(jid, State="cancelado"); all_ok = False
                except Exception as e:
                    upd(jid, State="erro", Error=human_err(e)); all_ok = False

            if op == "move":
                # só apaga do iPhone se TUDO foi copiado e conferido
                jid = new_job(f"{leaf} (apagar do iPhone)", "", state="apagando")
                if all_ok:
                    try:
                        await ha.rm(f"{base}/{leaf}", force=True)
                        upd(jid, State="movido")
                    except Exception as e:
                        upd(jid, State="erro", Error="copiado, mas não apagou do iPhone: " + human_err(e))
                else:
                    upd(jid, State="cancelado", Error="nada foi apagado do iPhone (a cópia não terminou)")
        except Exception as e:
            jid = new_job(leaf, "", state="erro")
            upd(jid, Error=human_err(e))
        finally:
            await ha.close()


# ----------------------------------------------------------------------------- prévia, mover, nova pasta

PREV = Path(os.environ.get("LOCALAPPDATA", ".")) / "iPhoneBiblioteca" / "previa"
PREVJOBS = {}   # arquivo do cache -> {"copied", "total", "state", "error"}


def prev_name(bundle, path):
    import hashlib
    return "a_" + hashlib.sha1(f"{bundle}|{path}".encode()).hexdigest()[:12] + Path(path).suffix.lower()


async def prepare(bundle, path):
    f = prev_name(bundle, path)
    local = PREV / f
    j = PREVJOBS.get(f)
    if j and j["state"] == "copiando":
        return {"ready": False, "f": f, **j}
    ld = await lockdown()
    ha = await HouseArrestService.create(ld, bundle, documents_only=True)
    try:
        remote = doc_path(path)
        size = (await ha.stat(remote)).get("st_size", 0)
        if local.exists() and local.stat().st_size == size:
            return {"ready": True, "f": f, "copied": size, "total": size}
        PREVJOBS[f] = {"copied": 0, "total": size, "state": "copiando", "error": None}
    finally:
        await ha.close()

    async def run_copy():
        ha2 = await HouseArrestService.create(await lockdown(), bundle, documents_only=True)
        try:
            await pull(ha2, remote, local, size, lambda d: PREVJOBS[f].update(copied=d))
            PREVJOBS[f]["state"] = "pronto"
        except Exception as e:
            PREVJOBS[f].update(state="erro", error=human_err(e))
        finally:
            await ha2.close()
    asyncio.ensure_future(run_copy())
    return {"ready": False, "f": f, **PREVJOBS[f]}


async def dirs(bundle):
    """Todas as pastas do app (para o 'Mover para pasta')."""
    ld = await lockdown()
    ha = await HouseArrestService.create(ld, bundle, documents_only=True)
    try:
        out = [""]

        async def walk(rel, depth):
            if depth > 6:
                return
            for n in sorted(await ha.listdir(doc_path(rel)), key=str.lower):
                if n in (".", "..") or n.startswith("."):
                    continue
                child = f"{rel}/{n}" if rel else n
                try:
                    if (await ha.stat(doc_path(child))).get("st_ifmt") == "S_IFDIR":
                        out.append(child)
                        await walk(child, depth + 1)
                except Exception:
                    pass
        await walk("", 0)
        return out
    finally:
        await ha.close()


async def move_in_app(bundle, paths, to_dir):
    ld = await lockdown()
    ha = await HouseArrestService.create(ld, bundle, documents_only=True)
    moved, errors = 0, []
    try:
        for p in paths:
            name = p.strip("/").split("/")[-1]
            target = f"{to_dir}/{name}" if to_dir else name
            if target.strip("/") == p.strip("/") or (to_dir + "/").startswith(p.strip("/") + "/"):
                errors.append(f"{name}: não dá para mover uma pasta para dentro dela mesma")
                continue
            try:
                if await ha.exists(doc_path(target)):
                    errors.append(f"{name}: já existe um item com esse nome lá")
                    continue
                await ha.rename(doc_path(p), doc_path(target))
                moved += 1
            except Exception as e:
                errors.append(f"{name}: {human_err(e)}")
        return {"ok": not errors, "moved": moved, "errors": errors}
    finally:
        await ha.close()


async def mkdir(bundle, path):
    ld = await lockdown()
    ha = await HouseArrestService.create(ld, bundle, documents_only=True)
    try:
        await ha.makedirs(doc_path(path))
        return {"ok": True}
    finally:
        await ha.close()


asyncio.run_coroutine_threadsafe(worker(), LOOP)

# ----------------------------------------------------------------------------- HTTP


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *a):
        pass

    def send(self, code, data, ctype="application/json; charset=utf-8"):
        if not isinstance(data, (bytes, bytearray)):
            data = json.dumps(data, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "max-age=86400" if ctype == "image/png" else "no-store")
        self.end_headers()
        self.wfile.write(data)

    MIME = {".mov": "video/mp4", ".mp4": "video/mp4", ".m4v": "video/mp4", ".jpg": "image/jpeg", ".jpeg": "image/jpeg",
            ".png": "image/png", ".gif": "image/gif", ".webp": "image/webp", ".heic": "image/heic",
            ".wav": "audio/wav", ".mp3": "audio/mpeg", ".m4a": "audio/mp4", ".aac": "audio/aac"}

    def serve_media(self, f):
        """Arquivo do cache de prévia, com suporte a Range (o player pula para qualquer ponto do vídeo)."""
        name = os.path.basename(f)
        path = PREV / name
        if not name or not path.is_file():
            return self.send(404, {})
        size = path.stat().st_size
        start, end, code = 0, size - 1, 200
        rng = self.headers.get("Range", "")
        if rng.startswith("bytes="):
            a, _, z = rng[6:].split(",")[0].partition("-")
            if a:
                start = int(a)
                end = int(z) if z else size - 1
            elif z:
                start = max(0, size - int(z))
            end = min(end, size - 1)
            code = 206
        self.send_response(code)
        self.send_header("Content-Type", self.MIME.get(path.suffix.lower(), "application/octet-stream"))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(end - start + 1))
        if code == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        try:
            with open(path, "rb") as fh:
                fh.seek(start)
                left = end - start + 1
                while left > 0:
                    chunk = fh.read(min(CHUNK, left))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
                    left -= len(chunk)
        except (ConnectionError, OSError):
            pass

    def allowed(self, path):
        """Só aceita chamadas do próprio app: Host local (contra DNS rebinding) e a chave da execução."""
        host = (self.headers.get("Host") or "").split(":")[0].lower()
        if host not in ("127.0.0.1", "localhost"):
            return False
        if path in ("/media", "/icon", "/ping"):  # leituras usadas por <video>/<img>
            return True
        return bool(TOKEN) and self.headers.get("X-IB-Token") == TOKEN

    def q(self):
        return {k: v[0] for k, v in parse_qs(urlparse(self.path).query).items()}

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}") if n else {}

    def do_GET(self):
        p, q = urlparse(self.path).path, self.q()
        if not self.allowed(p):
            return self.send(403, {"error": "acesso negado"})
        try:
            if p == "/info":
                return self.send(200, run(info(), 20))
            if p == "/apps":
                return self.send(200, {"apps": run(apps(), 60)})
            if p == "/icon":
                data = run(icon(q["bundle"]), 20)
                return self.send(200, data, "image/png") if data else self.send(404, {})
            if p == "/ls":
                return self.send(200, {"items": run(ls(q["bundle"], q.get("path", "")), 60)})
            if p == "/jobs":
                with JLOCK:
                    return self.send(200, {"jobs": [dict(JOBS[i]) for i in ORDER]})
            if p == "/ping":
                return self.send(200, {"ok": True})
            if p == "/prepare":
                return self.send(200, run(prepare(q["bundle"], q["path"]), 30))
            if p == "/dirs":
                return self.send(200, {"dirs": run(dirs(q["bundle"]), 60)})
            if p == "/media":
                return self.serve_media(q.get("f", ""))
        except Exception as e:
            return self.send(200 if p == "/info" else 500, {"connected": False, "error": human_err(e)})
        self.send(404, {})

    def do_POST(self):
        p = urlparse(self.path).path
        if not self.allowed(p) or p in ("/media", "/icon", "/ping"):
            return self.send(403, {"error": "acesso negado"})
        b = self.body()
        if p == "/copy":
            # flat=True: "Exportar para…" (direto na pasta escolhida); move=True: apaga do iPhone depois de conferir
            op = "move" if b.get("move") else ("export-flat" if b.get("flat") else "copy")
            for path in b.get("paths", []):
                LOOP.call_soon_threadsafe(QUEUE.put_nowait, (op, b["bundle"], b.get("appName", b["bundle"]), path, b["dest"]))
            return self.send(200, {"ok": True})
        if p == "/delete":
            for path in b.get("paths", []):
                LOOP.call_soon_threadsafe(QUEUE.put_nowait, ("delete", b["bundle"], "", path, ""))
            return self.send(200, {"ok": True})
        if p == "/move":
            try:
                return self.send(200, run(move_in_app(b["bundle"], b.get("paths", []), b.get("to", "").strip("/")), 60))
            except Exception as e:
                return self.send(200, {"ok": False, "errors": [human_err(e)]})
        if p == "/mkdir":
            try:
                return self.send(200, run(mkdir(b["bundle"], b["path"]), 30))
            except Exception as e:
                return self.send(200, {"ok": False, "error": human_err(e)})
        if p == "/cancel":
            CANCEL.set()
            with JLOCK:
                for j in JOBS.values():
                    if j["State"] == "na fila":
                        j["State"] = "cancelado"
            return self.send(200, {"ok": True})
        if p == "/clear":
            with JLOCK:
                ORDER[:] = [i for i in ORDER if JOBS[i]["State"] in ("na fila", "copiando")]
            return self.send(200, {"ok": True})
        if p == "/quit":
            self.send(200, {"ok": True})
            threading.Thread(target=lambda: (time.sleep(0.2), os._exit(0))).start()
            return
        self.send(404, {})


def main():
    global TOKEN
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8790
    parent = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    TOKEN = sys.argv[3] if len(sys.argv) > 3 else ""
    class Srv(ThreadingHTTPServer):
        def handle_error(self, request, client_address):
            if isinstance(sys.exc_info()[1], (ConnectionError, TimeoutError)):
                return  # o player fecha conexões ao pular no vídeo: normal
            super().handle_error(request, client_address)

    srv = Srv(("127.0.0.1", port), H)
    srv.daemon_threads = True
    if parent:  # fecha junto com o app principal
        def watch():
            import ctypes
            k = ctypes.windll.kernel32
            h = k.OpenProcess(0x00100000, False, parent)  # SYNCHRONIZE
            if h:
                k.WaitForSingleObject(h, 0xFFFFFFFF)
            os._exit(0)
        threading.Thread(target=watch, daemon=True).start()
    print(f"helper pronto na porta {port}", flush=True)
    srv.serve_forever()


if __name__ == "__main__":
    main()
