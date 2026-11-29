// iPhone Biblioteca — executável do app (janela própria, ícone próprio).
// Compilado pelo instalador com o compilador do .NET Framework que já vem no Windows (C# 5):
//   csc /target:winexe /win32icon:app.ico /r:Microsoft.Web.WebView2.Core.dll /r:Microsoft.Web.WebView2.WinForms.dll ...
// A janela abre na hora com uma tela de "Abrindo…"; o servidor local (iPhoneBiblioteca.ps1) sobe em paralelo,
// sem console, e fecha sozinho quando esta janela fecha.
using System;
using System.Diagnostics;
using System.Drawing;
using System.Collections.Generic;
using System.IO;
using System.Net;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Threading.Tasks;
using System.Web.Script.Serialization;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;

namespace IphoneBiblioteca
{
    static class Program
    {
        [STAThread]
        static void Main()
        {
            bool first;
            var mutex = new Mutex(true, "iPhoneBiblioteca.App", out first);
            var showSignal = new EventWaitHandle(false, EventResetMode.AutoReset, "iPhoneBiblioteca.Show");
            if (!first) { showSignal.Set(); return; } // já aberto: só traz a janela para frente
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm(showSignal));
            GC.KeepAlive(mutex);
        }
    }

    class MainForm : Form
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
        [StructLayout(LayoutKind.Sequential)] struct MARGINS { public int l, r, t, b; }
        [DllImport("dwmapi.dll")] static extern int DwmExtendFrameIntoClientArea(IntPtr h, ref MARGINS m);
        [DllImport("user32.dll")] static extern bool ReleaseCapture();
        [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
        [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);

        static readonly Color Bg = Color.FromArgb(0x1c, 0x1c, 0x1e);
        readonly string appDir = AppDomain.CurrentDomain.BaseDirectory;
        readonly string dataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "iPhoneBiblioteca");
        readonly WebView2 wv = new WebView2();
        Process server;
        string serverUrl, serverErr = "";
        bool webReady, navigated;
        string updateVersion, updateFile;   // atualização baixada e conferida, pronta para instalar
        bool updateLaunched;

        public MainForm(EventWaitHandle showSignal)
        {
            Text = "iPhone Biblioteca";
            BackColor = Bg;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.CenterScreen;
            Size = new Size(900, 620);          // compacto por padrão
            MinimumSize = new Size(560, 420);
            RestoreBounds_();                   // volta com o tamanho/posição da última vez
            FormClosing += delegate { SaveBounds(); };
            FormClosed += delegate { ApplyUpdateOnExit(); };
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            wv.Dock = DockStyle.Fill;
            wv.DefaultBackgroundColor = Bg;
            Controls.Add(wv);

            Load += delegate { InitWebView(); };
            Resize += delegate { Post(WindowState == FormWindowState.Maximized ? "maximized" : "normal"); };

            var t = new Thread(() => { while (showSignal.WaitOne()) BeginInvoke((Action)BringUp); });
            t.IsBackground = true; t.Start();
        }

        // minimizar pela barra de tarefas e animações de janela, mesmo sem moldura
        protected override CreateParams CreateParams
        {
            get { var cp = base.CreateParams; cp.Style |= 0x00020000 | 0x00010000; return cp; }
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            int v = 1; DwmSetWindowAttribute(Handle, 20, ref v, 4);   // modo escuro
            v = 2; DwmSetWindowAttribute(Handle, 33, ref v, 4);       // cantos arredondados (Windows 11)
            var m = new MARGINS(); m.t = 1; DwmExtendFrameIntoClientArea(Handle, ref m); // sombra
            StartServer(); // sobe em paralelo com o WebView2 (aqui a janela já existe para receber o endereço)
        }

        // ------------------------------------------------------------------ tamanho/posição lembrados
        string BoundsFile { get { return Path.Combine(dataDir, "janela.txt"); } }

        void RestoreBounds_()
        {
            try
            {
                var p = File.ReadAllText(BoundsFile).Split(',');
                var r = new Rectangle(int.Parse(p[0]), int.Parse(p[1]), int.Parse(p[2]), int.Parse(p[3]));
                // só usa se ainda couber em alguma tela (monitor desconectado, resolução mudou…)
                foreach (var s in Screen.AllScreens)
                    if (s.WorkingArea.IntersectsWith(r) && r.Width >= MinimumSize.Width && r.Height >= MinimumSize.Height)
                    {
                        StartPosition = FormStartPosition.Manual; Bounds = r;
                        if (p.Length > 4 && p[4] == "max") Load += delegate { MaximizedBounds = Screen.FromControl(this).WorkingArea; WindowState = FormWindowState.Maximized; };
                        return;
                    }
            }
            catch { }
        }

        void SaveBounds()
        {
            try
            {
                var r = WindowState == FormWindowState.Normal ? Bounds : RestoreBounds;
                Directory.CreateDirectory(dataDir);
                File.WriteAllText(BoundsFile, r.X + "," + r.Y + "," + r.Width + "," + r.Height + "," + (WindowState == FormWindowState.Maximized ? "max" : "normal"));
            }
            catch { }
        }

        void BringUp()
        {
            if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
            Show(); Activate(); SetForegroundWindow(Handle);
        }

        // ------------------------------------------------------------------ servidor local
        void StartServer()
        {
            string script = Path.Combine(appDir, "iPhoneBiblioteca.ps1");
            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            var psi = new ProcessStartInfo(ps,
                "-NoProfile -STA -ExecutionPolicy Bypass -File \"" + script + "\" -SemJanela -Pai " + Process.GetCurrentProcess().Id);
            psi.UseShellExecute = false; psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
            psi.WorkingDirectory = appDir;
            // módulos do PowerShell 7 herdados do ambiente quebram o Windows PowerShell 5.1: usa o padrão dele
            psi.EnvironmentVariables.Remove("PSModulePath");
            try
            {
                server = new Process(); server.StartInfo = psi; server.EnableRaisingEvents = true;
                server.OutputDataReceived += (s, e) =>
                {
                    if (e.Data == null || serverUrl != null) return;
                    var mt = Regex.Match(e.Data, @"http://localhost:\d+/");
                    if (mt.Success) { serverUrl = mt.Value; BeginInvoke((Action)TryNavigate); }
                };
                server.ErrorDataReceived += (s, e) => { if (e.Data != null) serverErr += e.Data + "\n"; };
                server.Exited += (s, e) => { if (serverUrl == null) BeginInvoke((Action)(() => ShowError("O serviço do app fechou ao iniciar."))); };
                server.Start(); server.BeginOutputReadLine(); server.BeginErrorReadLine();
            }
            catch (Exception ex) { ShowError("Não consegui iniciar o serviço do app: " + ex.Message); }
        }

        // ------------------------------------------------------------------ WebView2
        async void InitWebView()
        {
            try
            {
                var env = await CoreWebView2Environment.CreateAsync(null, Path.Combine(dataDir, "janela"), null);
                await wv.EnsureCoreWebView2Async(env);
            }
            catch (Exception ex)
            {
                MessageBox.Show("Não consegui abrir a janela do app.\n" + ex.Message + "\n\nRode \"Instalar iPhone Biblioteca\" de novo.", "iPhone Biblioteca");
                Close(); return;
            }
            var st = wv.CoreWebView2.Settings;
            st.AreDefaultContextMenusEnabled = false;
            st.AreDevToolsEnabled = false;
            st.IsStatusBarEnabled = false;
            st.IsZoomControlEnabled = false;
            st.AreBrowserAcceleratorKeysEnabled = false;
            st.IsPasswordAutosaveEnabled = false;
            st.IsGeneralAutofillEnabled = false;
            wv.CoreWebView2.NewWindowRequested += (s, e) => { e.Handled = true; };
            wv.CoreWebView2.WebMessageReceived += OnWebMessage;
            // a página recarregou? avisa de novo se há atualização pronta
            wv.CoreWebView2.NavigationCompleted += (s, e) => { if (updateVersion != null) Post("update:" + updateVersion); };
            webReady = true;
            Task.Run(() => CheckForUpdate());   // em segundo plano; sem internet, não faz nada
            if (serverUrl == null) wv.CoreWebView2.NavigateToString(LoadingHtml(null));
            TryNavigate();
        }

        void TryNavigate()
        {
            if (!webReady || serverUrl == null || navigated) return;
            navigated = true;
            wv.CoreWebView2.Navigate(serverUrl);
        }

        void ShowError(string msg)
        {
            if (!webReady) { MessageBox.Show(msg + "\n" + serverErr, "iPhone Biblioteca"); Close(); return; }
            var last = serverErr.Length > 600 ? serverErr.Substring(serverErr.Length - 600) : serverErr;
            wv.CoreWebView2.NavigateToString(LoadingHtml(msg + (last.Length > 0 ? "\n\n" + last : "")));
        }

        void Post(string msg)
        {
            if (wv.CoreWebView2 != null) try { wv.CoreWebView2.PostWebMessageAsString(msg); } catch { }
        }

        void OnWebMessage(object sender, CoreWebView2WebMessageReceivedEventArgs e)
        {
            string msg; try { msg = e.TryGetWebMessageAsString(); } catch { return; }
            switch (msg)
            {
                case "update-now": RunUpdateNow(); return;
                case "drag": ReleaseCapture(); SendMessage(Handle, 0xA1, (IntPtr)2, IntPtr.Zero); return;
                case "close": Close(); return;
                case "min": WindowState = FormWindowState.Minimized; return;
                case "max":
                    if (WindowState == FormWindowState.Maximized) WindowState = FormWindowState.Normal;
                    else { MaximizedBounds = Screen.FromControl(this).WorkingArea; WindowState = FormWindowState.Maximized; }
                    return;
            }
            if (msg.StartsWith("resize:"))
            {
                int ht = 0;
                switch (msg.Substring(7))
                {
                    case "n": ht = 12; break; case "s": ht = 15; break; case "w": ht = 10; break; case "e": ht = 11; break;
                    case "nw": ht = 13; break; case "ne": ht = 14; break; case "sw": ht = 16; break; case "se": ht = 17; break;
                }
                if (ht != 0) { ReleaseCapture(); SendMessage(Handle, 0xA1, (IntPtr)ht, IntPtr.Zero); }
            }
        }

        // ------------------------------------------------------------------ atualização automática
        // Procura a release mais nova no GitHub; se for mais nova que a instalada, baixa o instalador,
        // confere o SHA-256 informado pelo GitHub e avisa a tela. Instala na hora (se a pessoa pedir) ou ao fechar.
        const string Repo = "Jhsperandio/iphone-biblioteca";
        const string SetupAsset = "iPhoneBiblioteca-Setup.exe";

        static string InstalledVersion(string appDir)
        {
            try { return File.ReadAllText(Path.Combine(appDir, "versao.txt")).Trim(); } catch { return "0.0.0"; }
        }

        static Version ParseVersion(string s)
        {
            Version v; return Version.TryParse((s ?? "").Trim().TrimStart('v', 'V'), out v) ? v : new Version(0, 0, 0);
        }

        static string Sha256(string file)
        {
            using (var sha = SHA256.Create()) using (var f = File.OpenRead(file))
                return BitConverter.ToString(sha.ComputeHash(f)).Replace("-", "").ToLowerInvariant();
        }

        void CheckForUpdate()
        {
            try
            {
                string current = InstalledVersion(appDir);
                ServicePointManager.SecurityProtocol |= SecurityProtocolType.Tls12;
                string json;
                using (var wc = new WebClient())
                {
                    wc.Headers[HttpRequestHeader.UserAgent] = "iPhoneBiblioteca/" + current;
                    wc.Headers[HttpRequestHeader.Accept] = "application/vnd.github+json";
                    wc.Encoding = Encoding.UTF8;
                    json = wc.DownloadString("https://api.github.com/repos/" + Repo + "/releases/latest");
                }
                var rel = new JavaScriptSerializer().DeserializeObject(json) as Dictionary<string, object>;
                if (rel == null) return;
                string tag = rel.ContainsKey("tag_name") ? rel["tag_name"] as string : null;
                if (ParseVersion(tag) <= ParseVersion(current)) return;          // já está na mais nova

                string url = null, digest = null;
                var assets = rel.ContainsKey("assets") ? rel["assets"] as object[] : null;
                if (assets != null)
                    foreach (var o in assets)
                    {
                        var a = o as Dictionary<string, object>;
                        if (a == null || (a["name"] as string) != SetupAsset) continue;
                        url = a["browser_download_url"] as string;
                        digest = a.ContainsKey("digest") ? a["digest"] as string : null;
                    }
                // sem instalador anexado (o robô ainda está gerando) ou sem hash para conferir: tenta na próxima abertura
                if (url == null || digest == null || !digest.StartsWith("sha256:")) return;
                string want = digest.Substring(7).ToLowerInvariant();

                string version = tag.TrimStart('v', 'V');
                string dir = Path.Combine(dataDir, "atualizacao");
                Directory.CreateDirectory(dir);
                string file = Path.Combine(dir, "iPhoneBiblioteca-Setup-" + version + ".exe");
                if (!File.Exists(file) || Sha256(file) != want)
                {
                    string part = file + ".part";
                    using (var wc = new WebClient())
                    {
                        wc.Headers[HttpRequestHeader.UserAgent] = "iPhoneBiblioteca/" + current;
                        wc.DownloadFile(url, part);
                    }
                    if (Sha256(part) != want) { File.Delete(part); return; }      // não confere: descarta
                    if (File.Exists(file)) File.Delete(file);
                    File.Move(part, file);
                }
                // limpa instaladores de versões antigas
                foreach (var old in Directory.GetFiles(dir, "iPhoneBiblioteca-Setup-*.exe"))
                    if (!string.Equals(old, file, StringComparison.OrdinalIgnoreCase)) try { File.Delete(old); } catch { }

                BeginInvoke((Action)(() => { updateVersion = version; updateFile = file; Post("update:" + version); }));
            }
            catch { /* sem internet ou GitHub fora do ar: o app segue normalmente */ }
        }

        void RunUpdateNow()
        {
            if (updateFile == null || !File.Exists(updateFile)) return;
            try
            {
                Process.Start(new ProcessStartInfo(updateFile, "/atualizar") { UseShellExecute = true });
                updateLaunched = true;
                Close();
            }
            catch { }
        }

        void ApplyUpdateOnExit()
        {
            // a pessoa fechou sem atualizar: instala em silêncio agora; na próxima abertura já é a versão nova
            if (updateLaunched || updateFile == null || !File.Exists(updateFile)) return;
            try { Process.Start(new ProcessStartInfo(updateFile, "/silencioso") { UseShellExecute = true }); } catch { }
        }

        // tela mostrada enquanto o serviço sobe (ou se ele falhar)
        static string LoadingHtml(string error)
        {
            var sb = new StringBuilder();
            sb.Append("<!doctype html><html><head><meta charset='utf-8'><style>");
            sb.Append("html,body{margin:0;height:100%;background:#1c1c1e;color:#f2f2f7;font:14px 'Segoe UI Variable Text','Segoe UI',sans-serif;user-select:none}");
            sb.Append(".bar{position:fixed;top:0;left:0;right:0;height:44px;display:flex;align-items:center;gap:8px;padding:0 16px}");
            sb.Append(".bar b{width:12px;height:12px;border-radius:50%;cursor:pointer}");
            sb.Append(".c{display:grid;place-items:center;height:100%;text-align:center}");
            sb.Append(".sp{width:26px;height:26px;margin:0 auto 14px;border:2.5px solid #3a3a3c;border-top-color:#f2f2f7;border-radius:50%;animation:r .8s linear infinite}");
            sb.Append("@keyframes r{to{transform:rotate(360deg)}} small{color:#8e8e93} pre{color:#8e8e93;font-size:11px;max-width:600px;white-space:pre-wrap;text-align:left}");
            sb.Append("</style></head><body><div class='bar' id='bar'>");
            sb.Append("<b style='background:#ff5f57' onclick=\"chrome.webview.postMessage('close')\"></b>");
            sb.Append("<b style='background:#febc2e' onclick=\"chrome.webview.postMessage('min')\"></b>");
            sb.Append("<b style='background:#28c840' onclick=\"chrome.webview.postMessage('max')\"></b></div><div class='c'><div>");
            if (error == null) sb.Append("<div class='sp'></div>Abrindo iPhone Biblioteca<br><small>Conectando ao iPhone…</small>");
            else sb.Append("Não consegui abrir o app<pre>" + WebUtility(error) + "</pre><small>Tente abrir de novo. Se continuar, rode \"Instalar iPhone Biblioteca\".</small>");
            sb.Append("</div></div><script>document.getElementById('bar').onmousedown=function(e){if(e.target.id==='bar')chrome.webview.postMessage('drag')};</script></body></html>");
            return sb.ToString();
        }

        static string WebUtility(string s)
        {
            return s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;");
        }
    }
}
