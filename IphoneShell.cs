using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using ComIStream = System.Runtime.InteropServices.ComTypes.IStream;
using STATSTG = System.Runtime.InteropServices.ComTypes.STATSTG;

namespace IphoneBib
{
    [ComImport, Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellItem
    {
        void BindToHandler(IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid bhid, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, out IntPtr ppv);
        void GetParent(out IShellItem ppsi);
        void GetDisplayName(uint sigdnName, out IntPtr ppszName);
        void GetAttributes(uint sfgaoMask, out uint psfgaoAttribs);
        void Compare(IShellItem psi, uint hint, out int piOrder);
    }

    [StructLayout(LayoutKind.Sequential)]
    public struct SIZE { public int cx; public int cy; }

    [ComImport, Guid("bcc18b79-ba16-442f-80c4-8a59c30c463b"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IShellItemImageFactory
    {
        [PreserveSig] int GetImage(SIZE size, int flags, out IntPtr phbm);
    }

    // IFileOperation (ordem da vtable importa)
    [ComImport, Guid("947aab5f-0a5c-4c13-b4d6-4bf7836fc9f8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    public interface IFileOperation
    {
        uint Advise(IntPtr pfops);
        void Unadvise(uint dwCookie);
        void SetOperationFlags(uint dwOperationFlags);
        void SetProgressMessage([MarshalAs(UnmanagedType.LPWStr)] string pszMessage);
        void SetProgressDialog(IntPtr popd);
        void SetProperties(IntPtr pproparray);
        void SetOwnerWindow(IntPtr hwndOwner);
        void ApplyPropertiesToItem(IShellItem psiItem);
        void ApplyPropertiesToItems(IntPtr punkItems);
        void RenameItem(IShellItem psiItem, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName, IntPtr pfopsItem);
        void RenameItems(IntPtr pUnkItems, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName);
        void MoveItem(IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszNewName, IntPtr pfopsItem);
        void MoveItems(IntPtr punkItems, IShellItem psiDestinationFolder);
        void CopyItem(IShellItem psiItem, IShellItem psiDestinationFolder, [MarshalAs(UnmanagedType.LPWStr)] string pszCopyName, IntPtr pfopsItem);
        void CopyItems(IntPtr punkItems, IShellItem psiDestinationFolder);
        void DeleteItem(IShellItem psiItem, IntPtr pfopsItem);
        void DeleteItems(IntPtr punkItems);
        void NewItem(IShellItem psiDestinationFolder, uint dwFileAttributes, [MarshalAs(UnmanagedType.LPWStr)] string pszName, [MarshalAs(UnmanagedType.LPWStr)] string pszTemplateName, IntPtr pfopsItem);
        void PerformOperations();
        [return: MarshalAs(UnmanagedType.Bool)] bool GetAnyOperationsAborted();
    }

    [StructLayout(LayoutKind.Sequential)]
    struct BITMAP { public int bmType, bmWidth, bmHeight, bmWidthBytes; public ushort bmPlanes, bmBitsPixel; public IntPtr bmBits; }

    [StructLayout(LayoutKind.Sequential)]
    struct BITMAPINFOHEADER
    {
        public int biSize, biWidth, biHeight; public ushort biPlanes, biBitCount;
        public int biCompression, biSizeImage, biXPelsPerMeter, biYPelsPerMeter, biClrUsed, biClrImportant;
    }

    public class CopyStatus
    {
        public string Id; public string Name; public string Dest; public string State = "na fila";
        public long Copied; public long Total; public string Error; public string Mode = "copy";
    }

    public static class Shell
    {
        [DllImport("shell32.dll", CharSet = CharSet.Unicode, PreserveSig = false)]
        static extern void SHCreateItemFromParsingName(string path, IntPtr pbc, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, [MarshalAs(UnmanagedType.Interface)] out IShellItem item);
        [DllImport("shell32.dll", PreserveSig = false)]
        static extern void SHGetIDListFromObject([MarshalAs(UnmanagedType.IUnknown)] object punk, out IntPtr ppidl);
        [DllImport("shell32.dll", PreserveSig = false)]
        static extern void SHCreateItemFromIDList(IntPtr pidl, [MarshalAs(UnmanagedType.LPStruct)] Guid riid, [MarshalAs(UnmanagedType.Interface)] out IShellItem item);
        [DllImport("ole32.dll")] static extern void CoTaskMemFree(IntPtr p);
        [DllImport("gdi32.dll")] static extern int GetObject(IntPtr h, int c, out BITMAP bm);
        [DllImport("gdi32.dll")] static extern int GetDIBits(IntPtr hdc, IntPtr hbm, uint start, uint lines, [Out] byte[] bits, ref BITMAPINFOHEADER bi, uint usage);
        [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr h);
        [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr hwnd);
        [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr hwnd, IntPtr hdc);

        static readonly Guid IID_IShellItem = new Guid("43826d1e-e718-42ee-bc55-a1e261c37bfe");
        static readonly Guid BHID_Stream = new Guid("1CEBB3AB-7C10-499a-A417-92CA16C4CB83");
        static readonly Guid IID_IStream = new Guid("0000000c-0000-0000-C000-000000000046");
        static readonly Guid CLSID_FileOperation = new Guid("3ad05575-8857-4850-9277-11b85bdb8e09");

        // ------------------------------------------------------------------ itens

        /// PIDL serializado (base64) de um FolderItem do Shell.Application — identifica o arquivo no iPhone.
        public static string IdOf(object folderItem)
        {
            IntPtr pidl; SHGetIDListFromObject(folderItem, out pidl);
            try
            {
                int len = 0;
                while (true) { ushort cb = (ushort)Marshal.ReadInt16(pidl, len); if (cb == 0) break; len += cb; }
                byte[] b = new byte[len + 2]; Marshal.Copy(pidl, b, 0, len);
                return Convert.ToBase64String(b);
            }
            finally { CoTaskMemFree(pidl); }
        }

        static IShellItem ItemFromId(string id)
        {
            byte[] b = Convert.FromBase64String(id);
            IntPtr p = Marshal.AllocCoTaskMem(b.Length);
            try { Marshal.Copy(b, 0, p, b.Length); IShellItem it; SHCreateItemFromIDList(p, IID_IShellItem, out it); return it; }
            finally { Marshal.FreeCoTaskMem(p); }
        }

        static IShellItem ItemFromPath(string path)
        {
            IShellItem it; SHCreateItemFromParsingName(path, IntPtr.Zero, IID_IShellItem, out it); return it;
        }

        // ------------------------------------------------------------------ imagens

        /// Miniatura (BMP) de um arquivo do iPhone. thumbOnly=true evita ícones genéricos.
        public static byte[] Thumbnail(string pidl, int size, bool thumbOnly) { return ImageOf(ItemFromId(pidl), size, thumbOnly ? 0x8 : 0x1); }

        /// Imagem grande (BMP) de um arquivo no PC — usa os codecs do Windows (inclui HEIC).
        public static byte[] ImageOfFile(string path, int size) { return ImageOf(ItemFromPath(path), size, 0x1); }

        static byte[] ImageOf(IShellItem it, int size, int flags)
        {
            try
            {
                var f = (IShellItemImageFactory)it;
                SIZE sz; sz.cx = size; sz.cy = size;
                IntPtr hbm;
                int hr = f.GetImage(sz, flags, out hbm);
                if (hr != 0 || hbm == IntPtr.Zero) return null;
                try { return HBitmapToBmp(hbm); } finally { DeleteObject(hbm); }
            }
            finally { Marshal.ReleaseComObject(it); }
        }

        static byte[] HBitmapToBmp(IntPtr hbm)
        {
            BITMAP bm;
            GetObject(hbm, Marshal.SizeOf(typeof(BITMAP)), out bm);
            int w = bm.bmWidth, h = Math.Abs(bm.bmHeight);
            var bi = new BITMAPINFOHEADER();
            bi.biSize = 40; bi.biWidth = w; bi.biHeight = -h; bi.biPlanes = 1; bi.biBitCount = 32;
            byte[] px = new byte[w * h * 4];
            IntPtr dc = GetDC(IntPtr.Zero);
            try { GetDIBits(dc, hbm, 0, (uint)h, px, ref bi, 0); } finally { ReleaseDC(IntPtr.Zero, dc); }
            for (int i = 3; i < px.Length; i += 4) px[i] = 255; // opaco
            var ms = new MemoryStream(54 + px.Length);
            var bw = new BinaryWriter(ms);
            bw.Write((byte)'B'); bw.Write((byte)'M'); bw.Write(54 + px.Length); bw.Write(0); bw.Write(54);
            bw.Write(40); bw.Write(w); bw.Write(-h); bw.Write((short)1); bw.Write((short)32);
            bw.Write(0); bw.Write(px.Length); bw.Write(2835); bw.Write(2835); bw.Write(0); bw.Write(0);
            bw.Write(px); bw.Flush();
            return ms.ToArray();
        }

        // ------------------------------------------------------------------ leitura e exclusão

        static ComIStream OpenStream(string pidl)
        {
            IShellItem it = ItemFromId(pidl);
            try
            {
                IntPtr p;
                it.BindToHandler(IntPtr.Zero, BHID_Stream, IID_IStream, out p);
                var s = (ComIStream)Marshal.GetObjectForIUnknown(p);
                Marshal.Release(p);
                return s;
            }
            finally { Marshal.ReleaseComObject(it); }
        }

        /// Apaga um arquivo do iPhone (sem lixeira: é definitivo).
        static void DeleteOnDevice(string pidl)
        {
            var op = (IFileOperation)Activator.CreateInstance(Type.GetTypeFromCLSID(CLSID_FileOperation));
            IShellItem it = null;
            try
            {
                op.SetOperationFlags(0x10 | 0x4 | 0x400 | 0x200); // sem confirmação, silencioso, sem janela de erro
                it = ItemFromId(pidl);
                op.DeleteItem(it, IntPtr.Zero);
                op.PerformOperations();
                if (op.GetAnyOperationsAborted()) throw new Exception("O iPhone recusou apagar o arquivo.");
            }
            finally
            {
                if (it != null) Marshal.ReleaseComObject(it);
                Marshal.ReleaseComObject(op);
            }
        }

        // ------------------------------------------------------------------ fila (cópia, mover, apagar, prévia)
        static readonly object Lock = new object();
        static readonly Queue<string[]> Pending = new Queue<string[]>(); // id, src, dest, ticks, mode
        static readonly Dictionary<string, CopyStatus> Statuses = new Dictionary<string, CopyStatus>();
        static readonly List<string> Order = new List<string>();
        static readonly HashSet<string> Deleted = new HashSet<string>();
        static Thread Worker;
        static volatile bool CancelFlag;

        public static bool IsDeleted(string id) { lock (Lock) return Deleted.Contains(id); }

        /// Chamado a cada nova leitura do iPhone: os ids recomeçam, e o que foi apagado já não aparece mais.
        public static void ClearDeleted() { lock (Lock) Deleted.Clear(); }

        /// mode: "copy" | "move" (copia, confere e apaga do iPhone) | "delete" | "preview" (cópia escondida para o cache)
        public static void Enqueue(string id, string name, string src, string dest, long total, long createdTicks, string mode)
        {
            lock (Lock)
            {
                var st = new CopyStatus(); st.Id = id; st.Name = name; st.Dest = dest; st.Total = total; st.Mode = mode;
                Statuses[id] = st; Order.Remove(id); Order.Add(id);
                Pending.Enqueue(new string[] { id, src, dest, createdTicks.ToString(), mode });
                CancelFlag = false;
                if (Worker == null || !Worker.IsAlive)
                {
                    Worker = new Thread(Work); Worker.IsBackground = true;
                    Worker.SetApartmentState(ApartmentState.STA); Worker.Start();
                }
            }
        }

        public static void Enqueue(string id, string name, string src, string dest, long total, long createdTicks)
        {
            Enqueue(id, name, src, dest, total, createdTicks, "copy");
        }

        public static void MarkSkipped(string id, string name, string dest, long total)
        {
            lock (Lock)
            {
                var st = new CopyStatus(); st.Id = id; st.Name = name; st.Dest = dest; st.Total = total; st.Copied = total; st.State = "já existia";
                Statuses[id] = st; Order.Remove(id); Order.Add(id);
            }
        }

        public static CopyStatus Get(string id)
        {
            lock (Lock) { CopyStatus s; return Statuses.TryGetValue(id, out s) ? s : null; }
        }

        public static void Cancel()
        {
            lock (Lock)
            {
                CancelFlag = true;
                var keep = new Queue<string[]>();
                while (Pending.Count > 0) { var j = Pending.Dequeue(); Statuses[j[0]].State = "cancelado"; }
            }
        }

        public static void ClearFinished()
        {
            lock (Lock)
            {
                Order.RemoveAll(id => Statuses[id].State != "na fila" && Statuses[id].State != "copiando" && Statuses[id].State != "apagando");
            }
        }

        public static CopyStatus[] Snapshot()
        {
            lock (Lock)
            {
                var r = new List<CopyStatus>();
                foreach (var id in Order)
                {
                    var s = Statuses[id]; var c = new CopyStatus();
                    c.Id = s.Id; c.Name = s.Name; c.Dest = s.Dest; c.State = s.State; c.Copied = s.Copied; c.Total = s.Total; c.Error = s.Error; c.Mode = s.Mode;
                    r.Add(c);
                }
                return r.ToArray();
            }
        }

        static void Set(CopyStatus st, string state) { lock (Lock) st.State = state; }

        static void Work()
        {
            while (true)
            {
                string[] job;
                lock (Lock) { if (Pending.Count == 0) { Worker = null; return; } job = Pending.Dequeue(); }
                CopyStatus st; lock (Lock) st = Statuses[job[0]];
                string mode = job[4];
                string itemId = job[0].StartsWith("prev:") ? job[0].Substring(5) : job[0];

                if (mode == "delete")
                {
                    Set(st, "apagando");
                    try { DeleteOnDevice(job[1]); lock (Lock) { st.State = "apagado do iPhone"; Deleted.Add(itemId); } }
                    catch (Exception ex) { lock (Lock) { st.State = "erro"; st.Error = ex.Message; } }
                    continue;
                }

                Set(st, "copiando");
                string part = job[2] + ".part";
                try
                {
                    Directory.CreateDirectory(Path.GetDirectoryName(job[2]));
                    ComIStream s = OpenStream(job[1]);
                    try
                    {
                        STATSTG stat; s.Stat(out stat, 1);
                        if (stat.cbSize > 0) lock (Lock) st.Total = stat.cbSize;
                        byte[] buf = new byte[1 << 20];
                        IntPtr pRead = Marshal.AllocHGlobal(4);
                        try
                        {
                            using (var fs = new FileStream(part, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 20))
                            {
                                while (true)
                                {
                                    if (CancelFlag && mode != "preview") throw new OperationCanceledException();
                                    s.Read(buf, buf.Length, pRead);
                                    int n = Marshal.ReadInt32(pRead);
                                    if (n <= 0) break;
                                    fs.Write(buf, 0, n);
                                    lock (Lock) st.Copied += n;
                                }
                            }
                        }
                        finally { Marshal.FreeHGlobal(pRead); }
                    }
                    finally { Marshal.ReleaseComObject(s); }

                    long got = new FileInfo(part).Length;
                    long expected; lock (Lock) expected = st.Total;
                    if (expected > 0 && got != expected) throw new IOException("A cópia veio incompleta (" + got + " de " + expected + " bytes).");
                    if (File.Exists(job[2])) File.Delete(job[2]);
                    File.Move(part, job[2]);
                    long ticks = long.Parse(job[3]);
                    if (ticks > 0)
                    {
                        var dt = new DateTime(ticks, DateTimeKind.Local);
                        File.SetCreationTime(job[2], dt); File.SetLastWriteTime(job[2], dt);
                    }
                    lock (Lock) { st.State = mode == "preview" ? "pronto" : "copiado"; st.Total = st.Copied; }

                    if (mode == "move")
                    {
                        // só apaga do iPhone depois da cópia conferida (tamanho igual)
                        Set(st, "apagando");
                        try { DeleteOnDevice(job[1]); lock (Lock) { st.State = "movido"; Deleted.Add(itemId); } }
                        catch (Exception ex) { lock (Lock) { st.State = "copiado"; st.Error = "não apagou do iPhone: " + ex.Message; } }
                    }
                }
                catch (OperationCanceledException)
                {
                    TryDelete(part); Set(st, "cancelado");
                }
                catch (Exception ex)
                {
                    TryDelete(part); lock (Lock) { st.State = "erro"; st.Error = ex.Message; }
                }
            }
        }

        static void TryDelete(string p) { try { if (File.Exists(p)) File.Delete(p); } catch { } }
    }
}
