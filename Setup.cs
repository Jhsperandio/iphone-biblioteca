// iPhone Biblioteca — instalador (iPhoneBiblioteca-Setup.exe).
// Um arquivo só: leva o app dentro (recursos embutidos), mostra o progresso de cada etapa e baixa o que faltar
// (Python, Dispositivos Apple, componente do iPhone, WebView2) rodando o Instalar.ps1. No fim registra o app em
// Configurações › Aplicativos, com desinstalador. Gerado por build.ps1 (compilador C# 5 que já vem no Windows).
//   iPhoneBiblioteca-Setup.exe               instala / atualiza
//   iPhoneBiblioteca-Setup.exe /atualizar    instala sem perguntar e reabre o app (usado pelo próprio app)
//   iPhoneBiblioteca-Setup.exe /silencioso   instala sem janela (atualização ao fechar o app)
//   Desinstalar.exe /desinstalar              (cópia deste .exe na pasta do app) remove o app
// A versão vem do versao.txt embutido (o build.ps1 também a grava nos atributos do .exe).
using System;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Win32;


namespace IphoneBibliotecaSetup
{
    static class Setup
    {
        public static readonly string Version = ReadText("app/versao.txt", "0.0.0").Trim();
        public const string AppName = "iPhone Biblioteca";
        public static readonly string AppDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\iPhoneBiblioteca");
        public static readonly string DataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "iPhoneBiblioteca");
        const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\iPhoneBiblioteca";

        [STAThread]
        static void Main(string[] args)
        {
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            string mode = args.Length > 0 ? args[0].Trim('/', '-').ToLower() : "";
            if (mode == "desinstalar") { Uninstall(); return; }
            Application.Run(new SetupForm(mode == "atualizar" || mode == "silencioso", mode == "atualizar", mode == "silencioso"));
        }

        static string ReadText(string res, string fallback)
        {
            try { using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream(res)) using (var r = new StreamReader(s)) return r.ReadToEnd(); }
            catch { return fallback; }
        }

        public static Icon AppIcon(int size)
        {
            try { using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("app/app.ico")) return new Icon(s, new Size(size, size)); }
            catch { return SystemIcons.Application; }
        }

        // imagem grande do ícone: lê o maior quadro (PNG) direto do .ico (Icon.ToBitmap não entende quadros PNG)
        public static Image AppImage()
        {
            try
            {
                byte[] b;
                using (var s = Assembly.GetExecutingAssembly().GetManifestResourceStream("app/app.ico"))
                using (var ms = new MemoryStream()) { s.CopyTo(ms); b = ms.ToArray(); }
                int n = BitConverter.ToUInt16(b, 4), best = -1, bestW = 0;
                for (int i = 0; i < n; i++) { int w = b[6 + 16 * i]; if (w == 0) w = 256; if (w > bestW) { bestW = w; best = i; } }
                int size = BitConverter.ToInt32(b, 6 + 16 * best + 8), off = BitConverter.ToInt32(b, 6 + 16 * best + 12);
                return Image.FromStream(new MemoryStream(b, off, size));
            }
            catch { return SystemIcons.Application.ToBitmap(); }
        }

        public static void Register()
        {
            // cópia do instalador vira o desinstalador
            string un = Path.Combine(AppDir, "Desinstalar.exe");
            try { File.Copy(Application.ExecutablePath, un, true); } catch { }
            using (var k = Registry.CurrentUser.CreateSubKey(UninstallKey))
            {
                k.SetValue("DisplayName", AppName);
                k.SetValue("DisplayVersion", Version);
                k.SetValue("Publisher", "Jhsperandio");
                k.SetValue("DisplayIcon", Path.Combine(AppDir, "iPhoneBiblioteca.exe"));
                k.SetValue("InstallLocation", AppDir);
                k.SetValue("UninstallString", "\"" + un + "\" /desinstalar");
                k.SetValue("URLInfoAbout", "https://github.com/Jhsperandio/iphone-biblioteca");
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                long kb = 0;
                try { foreach (var f in Directory.GetFiles(AppDir)) kb += new FileInfo(f).Length / 1024; } catch { }
                k.SetValue("EstimatedSize", (int)kb, RegistryValueKind.DWord);
            }
        }

        static void Uninstall()
        {
            var ok = MessageBox.Show("Remover o " + AppName + " deste computador?\n\nOs vídeos e arquivos que você já copiou para o PC não são apagados.",
                AppName, MessageBoxButtons.YesNo, MessageBoxIcon.Question);
            if (ok != DialogResult.Yes) return;
            foreach (var p in Process.GetProcessesByName("iPhoneBiblioteca")) { try { p.Kill(); p.WaitForExit(3000); } catch { } }
            System.Threading.Thread.Sleep(2500); // o serviço e o componente do iPhone fecham sozinhos sem o app
            foreach (var lnk in new[] {
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), AppName + ".lnk"),
                Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), AppName + ".lnk") })
                try { File.Delete(lnk); } catch { }
            try { Registry.CurrentUser.DeleteSubKeyTree(UninstallKey, false); } catch { }
            try { Directory.Delete(DataDir, true); } catch { }
            // a pasta do app (onde este desinstalador está) é apagada logo depois que ele fecha
            try
            {
                var psi = new ProcessStartInfo("cmd.exe", "/c timeout /t 2 /nobreak >nul & rmdir /s /q \"" + AppDir + "\"");
                psi.CreateNoWindow = true; psi.UseShellExecute = false; psi.WorkingDirectory = Path.GetTempPath();
                Process.Start(psi);
            }
            catch { }
            MessageBox.Show(AppName + " foi removido.\n\nO Python e o app Dispositivos Apple continuam instalados (outros programas podem usá-los); se quiser, remova-os em Configurações › Aplicativos.",
                AppName, MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
    }

    class SetupForm : Form
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);

        static readonly Color Bg = Color.FromArgb(0x1c, 0x1c, 0x1e), Block = Color.FromArgb(0x2c, 0x2c, 0x2e), Sep = Color.FromArgb(0x3a, 0x3a, 0x3c),
            TextC = Color.FromArgb(0xf2, 0xf2, 0xf7), Muted = Color.FromArgb(0x8e, 0x8e, 0x93), Blue = Color.FromArgb(0x0a, 0x84, 0xff),
            Green = Color.FromArgb(0x30, 0xd1, 0x58), Red = Color.FromArgb(0xff, 0x45, 0x3a), Orange = Color.FromArgb(0xff, 0x9f, 0x0a);

        static readonly string[] Steps = {
            "Copiar o aplicativo", "Python", "Dispositivos Apple (driver da Apple)", "Componente do iPhone",
            "Janela do app (WebView2)", "Montar o aplicativo", "Atalhos" };

        readonly Label[] icons = new Label[Steps.Length], details = new Label[Steps.Length];
        readonly int[] state = new int[Steps.Length]; // 0 espera, 1 rodando, 2 ok, 3 falhou
        readonly Label note;
        readonly Panel bar;
        readonly Button primary, secondary;
        readonly Timer spin = new Timer();
        int spinFrame, current = -1;
        Process proc;
        string tempDir;
        bool done, running;
        readonly bool auto, relaunch, hidden;

        // auto: instala sem esperar clique; relaunch: reabre o app no fim; hidden: sem janela (atualização silenciosa)
        public SetupForm(bool auto, bool relaunch, bool hidden)
        {
            this.auto = auto; this.relaunch = relaunch; this.hidden = hidden;
            if (hidden) { ShowInTaskbar = false; Opacity = 0; WindowState = FormWindowState.Minimized; }
            if (auto) Shown += delegate { StartInstall(); };
            Text = "Instalar " + Setup.AppName;
            Icon = Setup.AppIcon(32);
            BackColor = Bg; ForeColor = TextC;
            Font = new Font("Segoe UI", 9.5f);
            FormBorderStyle = FormBorderStyle.FixedSingle; MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            ClientSize = new Size(500, 470);
            AutoScaleMode = AutoScaleMode.Dpi;

            var pic = new PictureBox { Image = Setup.AppImage(), SizeMode = PictureBoxSizeMode.Zoom, Bounds = new Rectangle(24, 22, 56, 56), BackColor = Color.Transparent };
            var title = new Label { Text = Setup.AppName, Font = new Font("Segoe UI Semibold", 16f), AutoSize = true, Location = new Point(92, 24) };
            var sub = new Label { Text = "Veja e copie fotos, vídeos e arquivos do iPhone pelo cabo.  v" + Setup.Version, ForeColor = Muted, AutoSize = true, Location = new Point(94, 56) };
            Controls.AddRange(new Control[] { pic, title, sub });

            var block = new RoundPanel { BackColor = Block, Bounds = new Rectangle(24, 96, 452, 36 * Steps.Length) };
            for (int i = 0; i < Steps.Length; i++)
            {
                int y = i * 36;
                if (i > 0) block.Controls.Add(new Panel { BackColor = Sep, Bounds = new Rectangle(44, y, 408, 1) });
                icons[i] = new Label { Text = "○", ForeColor = Muted, Font = new Font("Segoe UI Symbol", 11f), TextAlign = ContentAlignment.MiddleCenter, Bounds = new Rectangle(10, y + 1, 26, 34), BackColor = Block };
                var name = new Label { Text = Steps[i], AutoSize = false, TextAlign = ContentAlignment.MiddleLeft, Bounds = new Rectangle(44, y + 1, 230, 34), BackColor = Block, ForeColor = TextC };
                details[i] = new Label { Text = "", ForeColor = Muted, AutoSize = false, TextAlign = ContentAlignment.MiddleRight, AutoEllipsis = true, Bounds = new Rectangle(270, y + 1, 170, 34), BackColor = Block, Font = new Font("Segoe UI", 8.5f) };
                block.Controls.AddRange(new Control[] { icons[i], name, details[i] });
            }
            Controls.Add(block);

            var track = new Panel { BackColor = Sep, Bounds = new Rectangle(24, 96 + 36 * Steps.Length + 18, 452, 4) };
            bar = new Panel { BackColor = Blue, Bounds = new Rectangle(0, 0, 0, 4) };
            track.Controls.Add(bar);
            Controls.Add(track);

            note = new Label { Text = "Usa a internet só durante a instalação (alguns minutos na primeira vez). Depois o app funciona offline.",
                ForeColor = Muted, AutoSize = false, Bounds = new Rectangle(24, track.Bottom + 10, 452, 40), Font = new Font("Segoe UI", 8.75f) };
            Controls.Add(note);

            primary = MakeButton("Instalar", true, new Rectangle(296, 412, 180, 36));
            secondary = MakeButton("Cancelar", false, new Rectangle(176, 412, 110, 36));
            primary.Click += delegate { OnPrimary(); };
            secondary.Click += delegate { Close(); };
            Controls.AddRange(new Control[] { primary, secondary });
            AcceptButton = primary;

            spin.Interval = 120;
            spin.Tick += delegate
            {
                spinFrame = (spinFrame + 1) % 4;
                if (current >= 0 && state[current] == 1) icons[current].Text = "◐◓◑◒"[spinFrame].ToString();
            };
            FormClosing += OnClosing;
        }

        protected override void OnHandleCreated(EventArgs e)
        {
            base.OnHandleCreated(e);
            int v = 1; DwmSetWindowAttribute(Handle, 20, ref v, 4); // barra de título escura
        }

        Button MakeButton(string text, bool isPrimary, Rectangle r)
        {
            var b = new Button { Text = text, Bounds = r, FlatStyle = FlatStyle.Flat, Cursor = Cursors.Hand,
                BackColor = isPrimary ? Blue : Block, ForeColor = isPrimary ? Color.White : Blue, Font = new Font("Segoe UI Semibold", 9.75f) };
            b.FlatAppearance.BorderSize = 0;
            b.FlatAppearance.MouseOverBackColor = isPrimary ? Color.FromArgb(0x40, 0x9c, 0xff) : Sep;
            return b;
        }

        void OnPrimary()
        {
            if (done) { LaunchApp(); Close(); return; }
            if (!running) StartInstall();
        }

        void SetState(int i, int s, string detail)
        {
            if (i < 0 || i >= Steps.Length) return;
            state[i] = s;
            icons[i].Text = s == 0 ? "○" : s == 1 ? "◐" : s == 2 ? "✓" : "!";
            icons[i].ForeColor = s == 2 ? Green : s == 3 ? Orange : s == 1 ? Blue : Muted;
            if (detail != null) details[i].Text = detail;
            int finished = 0; foreach (var x in state) if (x >= 2) finished++;
            bar.Width = (int)(bar.Parent.Width * (finished + (s == 1 ? 0.4 : 0)) / Steps.Length);
        }

        // ------------------------------------------------------------------ instalação
        void StartInstall()
        {
            running = true; primary.Enabled = false; primary.Text = "Instalando…"; secondary.Enabled = false;
            note.Text = auto ? "Atualizando para a versão " + Setup.Version + "…" : "Instalando… Se o Windows pedir permissão (ex.: Microsoft Store), confirme.";
            spin.Start();
            try
            {
                tempDir = Path.Combine(Path.GetTempPath(), "iPhoneBibliotecaSetup_" + Guid.NewGuid().ToString("N").Substring(0, 8));
                Directory.CreateDirectory(tempDir);
                var asm = Assembly.GetExecutingAssembly();
                foreach (var res in asm.GetManifestResourceNames())
                {
                    if (!res.StartsWith("app/")) continue;
                    using (var s = asm.GetManifestResourceStream(res))
                    using (var f = File.Create(Path.Combine(tempDir, res.Substring(4)))) s.CopyTo(f);
                }
            }
            catch (Exception ex) { Finish(-1, "Não consegui preparar os arquivos: " + ex.Message); return; }

            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            var psi = new ProcessStartInfo(ps, "-NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(tempDir, "Instalar.ps1") + "\"");
            psi.UseShellExecute = false; psi.CreateNoWindow = true;
            psi.RedirectStandardOutput = true; psi.RedirectStandardError = true;
            psi.StandardOutputEncoding = Encoding.UTF8; psi.StandardErrorEncoding = Encoding.UTF8;
            psi.WorkingDirectory = tempDir;
            psi.EnvironmentVariables.Remove("PSModulePath");
            proc = new Process { StartInfo = psi, EnableRaisingEvents = true };
            proc.OutputDataReceived += (s, e) => { if (e.Data != null) BeginInvoke((Action<string>)OnLine, e.Data); };
            proc.ErrorDataReceived += (s, e) => { if (!string.IsNullOrWhiteSpace(e.Data)) BeginInvoke((Action<string>)OnLine, "    ✗ " + e.Data.Trim()); };
            proc.Exited += (s, e) => BeginInvoke((Action)(() => Finish(proc.ExitCode, null)));
            try { proc.Start(); proc.BeginOutputReadLine(); proc.BeginErrorReadLine(); }
            catch (Exception ex) { Finish(-1, "Não consegui iniciar a instalação: " + ex.Message); }
        }

        // lê o progresso que o Instalar.ps1 escreve ("  2. Python 3", "    ✓ já instalado", "    ✗ …", "    baixando…")
        void OnLine(string line)
        {
            var m = Regex.Match(line, @"^\s*(\d)\.\s");
            if (m.Success)
            {
                int n = int.Parse(m.Groups[1].Value) - 1;
                if (current >= 0 && state[current] == 1) SetState(current, 2, null);
                current = n; SetState(n, 1, "verificando…"); return;
            }
            string t = line.Trim();
            if (t.Length == 0 || current < 0) return;
            if (t.StartsWith("✓")) { SetState(current, 2, Short(t.Substring(1).Trim())); return; }
            if (t.StartsWith("✗")) { SetState(current, 3, Short(t.Substring(1).Trim())); return; }
            if (state[current] == 1 && !t.StartsWith("(")) details[current].Text = Short(t);
        }

        static string Short(string s)
        {
            if (s.StartsWith("já instalado")) return "já instalado";
            if (s.StartsWith("C:\\") || s.Contains("\\Programs\\") || s.StartsWith("Área de Trabalho")) return "pronto";
            return s.Length > 60 ? s.Substring(0, 57) + "…" : s;
        }

        void Finish(int code, string error)
        {
            spin.Stop(); running = false;
            if (current >= 0 && state[current] == 1) SetState(current, code == 0 ? 2 : 3, null);
            try { if (tempDir != null) Directory.Delete(tempDir, true); } catch { }
            bool appOk = File.Exists(Path.Combine(Setup.AppDir, "iPhoneBiblioteca.exe"));
            if (error == null && appOk && (code == 0 || code == 2))
            {
                try { Setup.Register(); } catch { }
                done = true;
                bar.Width = bar.Parent.Width; bar.BackColor = code == 0 ? Green : Orange;
                note.Text = code == 0
                    ? "Pronto! Conecte o iPhone, desbloqueie e toque em \"Confiar\". O atalho está na Área de Trabalho e no Menu Iniciar."
                    : "Instalado com avisos (veja os itens com !). A galeria funciona; a aba Arquivos e o nome do iPhone precisam dos itens que falharam. Rode o instalador de novo para tentar outra vez.";
                primary.Text = "Abrir o iPhone Biblioteca"; primary.Enabled = true;
                secondary.Text = "Fechar"; secondary.Enabled = true;
                if (auto)
                {
                    if (relaunch) LaunchApp();
                    var t = new Timer { Interval = hidden ? 10 : 1500 };
                    t.Tick += delegate { t.Stop(); Close(); }; t.Start();
                }
            }
            else
            {
                bar.BackColor = Red;
                note.Text = (error ?? "A instalação não terminou.") + " Verifique a internet e rode o instalador de novo.";
                primary.Text = "Tentar de novo"; primary.Enabled = true; secondary.Text = "Fechar"; secondary.Enabled = true;
                if (hidden) { Close(); return; }   // atualização silenciosa que falhou: a versão antiga continua funcionando
                for (int i = 0; i < state.Length; i++) if (state[i] == 1) SetState(i, 3, null);
                current = -1; for (int i = 0; i < state.Length; i++) if (state[i] != 2) SetState(i, 0, "");
            }
        }

        void LaunchApp()
        {
            try { Process.Start(new ProcessStartInfo(Path.Combine(Setup.AppDir, "iPhoneBiblioteca.exe")) { UseShellExecute = true }); } catch { }
        }

        void OnClosing(object sender, FormClosingEventArgs e)
        {
            if (!running) return;
            if (MessageBox.Show("A instalação ainda está em andamento. Cancelar?", Setup.AppName, MessageBoxButtons.YesNo, MessageBoxIcon.Warning) != DialogResult.Yes)
            { e.Cancel = true; return; }
            try { if (proc != null && !proc.HasExited) proc.Kill(); } catch { }
        }
    }

    // bloco com cantos arredondados (como os grupos de Ajustes)
    class RoundPanel : Panel
    {
        protected override void OnResize(EventArgs e)
        {
            base.OnResize(e);
            int r = 12; var p = new GraphicsPath();
            p.AddArc(0, 0, r * 2, r * 2, 180, 90); p.AddArc(Width - r * 2, 0, r * 2, r * 2, 270, 90);
            p.AddArc(Width - r * 2, Height - r * 2, r * 2, r * 2, 0, 90); p.AddArc(0, Height - r * 2, r * 2, r * 2, 90, 90);
            p.CloseFigure(); Region = new Region(p);
        }
    }
}
