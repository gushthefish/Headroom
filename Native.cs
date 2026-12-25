// Headroom native helpers:
//  - Audio: which processes are playing sound right now (Windows Core Audio, read only)
//  - Win32: minimize a process's windows without stealing focus
//  - AppRow / RuleRow / Chip: data objects the window binds to
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Runtime.InteropServices;

namespace Headroom
{
    // ------------------------------------------------------------------ audio
    [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceEnumerator
    {
        [PreserveSig] int EnumAudioEndpoints(int dataFlow, int stateMask, out IMMDeviceCollection devices);
    }

    [ComImport, Guid("0BD7A1BE-7A1A-44DB-8397-CC5392387B5E"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDeviceCollection
    {
        [PreserveSig] int GetCount(out int count);
        [PreserveSig] int Item(int index, out IMMDevice device);
    }

    [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IMMDevice
    {
        [PreserveSig] int Activate(ref Guid iid, int clsCtx, IntPtr activationParams, [MarshalAs(UnmanagedType.IUnknown)] out object iface);
    }

    [ComImport, Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionManager2
    {
        [PreserveSig] int GetAudioSessionControl(IntPtr a, int b, out IntPtr c);
        [PreserveSig] int GetSimpleAudioVolume(IntPtr a, int b, out IntPtr c);
        [PreserveSig] int GetSessionEnumerator(out IAudioSessionEnumerator e);
    }

    [ComImport, Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionEnumerator
    {
        [PreserveSig] int GetCount(out int count);
        [PreserveSig] int GetSession(int index, [MarshalAs(UnmanagedType.IUnknown)] out object session);
    }

    [ComImport, Guid("bfb7ff88-7239-4fc9-8fa2-07c950be9c6d"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioSessionControl2
    {
        [PreserveSig] int GetState(out int state);
        [PreserveSig] int GetDisplayName(out IntPtr name);
        [PreserveSig] int SetDisplayName(IntPtr a, IntPtr b);
        [PreserveSig] int GetIconPath(out IntPtr path);
        [PreserveSig] int SetIconPath(IntPtr a, IntPtr b);
        [PreserveSig] int GetGroupingParam(out Guid g);
        [PreserveSig] int SetGroupingParam(IntPtr a, IntPtr b);
        [PreserveSig] int RegisterAudioSessionNotification(IntPtr a);
        [PreserveSig] int UnregisterAudioSessionNotification(IntPtr a);
        [PreserveSig] int GetSessionIdentifier(out IntPtr id);
        [PreserveSig] int GetSessionInstanceIdentifier(out IntPtr id);
        [PreserveSig] int GetProcessId(out uint pid);
    }

    [ComImport, Guid("C02216F6-8C67-4B5B-9D00-D008E73E0064"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IAudioMeterInformation
    {
        [PreserveSig] int GetPeakValue(out float peak);
    }

    [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")]
    class MMDeviceEnumeratorComObject { }

    public static class Audio
    {
        // dataFlow 0 = speakers/headphones. requireSound = only sessions above silence.
        public static int[] ActiveProcessIds(int dataFlow, bool requireSound)
        {
            var result = new HashSet<int>();
            try
            {
                var enumerator = (IMMDeviceEnumerator)new MMDeviceEnumeratorComObject();
                IMMDeviceCollection devices;
                if (enumerator.EnumAudioEndpoints(dataFlow, 1, out devices) != 0) return new int[0];
                int deviceCount;
                devices.GetCount(out deviceCount);
                Guid managerId = typeof(IAudioSessionManager2).GUID;
                for (int d = 0; d < deviceCount; d++)
                {
                    try
                    {
                        IMMDevice device;
                        if (devices.Item(d, out device) != 0) continue;
                        object managerObj;
                        if (device.Activate(ref managerId, 23, IntPtr.Zero, out managerObj) != 0) continue;
                        IAudioSessionEnumerator sessions;
                        if (((IAudioSessionManager2)managerObj).GetSessionEnumerator(out sessions) != 0) continue;
                        int count;
                        sessions.GetCount(out count);
                        for (int i = 0; i < count; i++)
                        {
                            object sessionObj;
                            if (sessions.GetSession(i, out sessionObj) != 0) continue;
                            var control = (IAudioSessionControl2)sessionObj;
                            int state; uint pid;
                            control.GetState(out state);
                            control.GetProcessId(out pid);
                            if (state != 1 || pid == 0) continue;
                            if (requireSound)
                            {
                                float peak = 0f;
                                var meter = sessionObj as IAudioMeterInformation;
                                if (meter != null) meter.GetPeakValue(out peak);
                                if (peak < 0.0005f) continue;
                            }
                            result.Add((int)pid);
                        }
                    }
                    catch { }
                }
            }
            catch { }
            var arr = new int[result.Count];
            result.CopyTo(arr);
            return arr;
        }
    }

    // ------------------------------------------------------------------ windows
    public static class Win32
    {
        delegate bool EnumProc(IntPtr hwnd, IntPtr lParam);
        [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
        [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
        [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool IsIconic(IntPtr hwnd);
        [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr hwnd, int cmd);
        [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr hwnd);
        [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr hwnd, uint cmd);
        [DllImport("psapi.dll")] static extern bool EmptyWorkingSet(IntPtr process);

        // Hands Headroom's unused memory back to Windows (used while it sits in the tray).
        public static void TrimMemory()
        {
            GC.Collect();
            GC.WaitForPendingFinalizers();
            GC.Collect();
            using (var me = System.Diagnostics.Process.GetCurrentProcess()) EmptyWorkingSet(me.Handle);
        }

        // Minimizes visible top-level windows of these processes, without activating them.
        public static int MinimizeWindowsOf(int[] pids)
        {
            var set = new HashSet<uint>();
            foreach (var p in pids) set.Add((uint)p);
            int n = 0;
            EnumWindows((h, l) =>
            {
                uint pid;
                GetWindowThreadProcessId(h, out pid);
                if (set.Contains(pid) && IsWindowVisible(h) && !IsIconic(h) && GetWindowTextLength(h) > 0 && GetWindow(h, 4) == IntPtr.Zero)
                {
                    ShowWindow(h, 7); // SW_SHOWMINNOACTIVE
                    n++;
                }
                return true;
            }, IntPtr.Zero);
            return n;
        }
    }

    // ------------------------------------------------------------------ data for the window
    public class Notify : INotifyPropertyChanged
    {
        public event PropertyChangedEventHandler PropertyChanged;
        protected void N(string p) { var h = PropertyChanged; if (h != null) h(this, new PropertyChangedEventArgs(p)); }
    }

    // ------------------------------------------------------------------ languages (3.0): English text in, your language out
    public static class Lang
    {
        class Pat { public string Head; public System.Text.RegularExpressions.Regex Rx; public string Out; }
        static Dictionary<string, string> exact; static List<Pat> pats; static Dictionary<string, string> memo;
        public static HashSet<string> Missed = new HashSet<string>();
        public static bool On { get { return exact != null; } }
        public static bool Load(string file, string code)
        {
            exact = null;
            var lines = System.IO.File.ReadAllLines(file, System.Text.Encoding.UTF8);
            int col = Array.IndexOf(lines[0].Split('\t'), code); if (col < 1) return false;
            var ex = new Dictionary<string, string>(); var ps = new List<Pat>();
            for (int i = 1; i < lines.Length; i++)
            {
                var p = lines[i].Split('\t'); if (p.Length <= col || p[col].Length == 0) continue;
                int b = p[0].IndexOf('{');
                if (b < 0) { ex[p[0]] = p[col]; continue; }
                var rx = System.Text.RegularExpressions.Regex.Escape(p[0]);
                rx = System.Text.RegularExpressions.Regex.Replace(rx, @"\\\{(\d)\\\#}", "(?<p$1>\\d[\\d.,\u00A0\u202F]*)");   // {0#} = a number
                rx = System.Text.RegularExpressions.Regex.Replace(rx, @"\\\{(\d)}", "(?<p$1>.+?)");
                ps.Add(new Pat { Head = p[0].Substring(0, b), Rx = new System.Text.RegularExpressions.Regex("^" + rx + "$", System.Text.RegularExpressions.RegexOptions.Singleline), Out = p[col] });
            }
            ps.Sort((x, y) => y.Rx.ToString().Length.CompareTo(x.Rx.ToString().Length));   // the most exact sentence wins
            pats = ps; memo = new Dictionary<string, string>(); exact = ex; return true;
        }
        public static string T(string s)
        {
            if (exact == null || string.IsNullOrEmpty(s)) return s;
            lock (exact)
            {
                string r; if (exact.TryGetValue(s, out r) || memo.TryGetValue(s, out r)) return r;
                r = s;
                foreach (var p in pats)
                {
                    if (!s.StartsWith(p.Head, StringComparison.Ordinal)) continue;
                    var m = p.Rx.Match(s); if (!m.Success) continue;
                    r = System.Text.RegularExpressions.Regex.Replace(p.Out, @"\{(\d)\}", q => m.Groups["p" + q.Groups[1].Value].Value); break;
                }
                if (memo.Count > 3000) memo.Clear();
                memo[s] = r; if (r == s && Missed.Count < 500) Missed.Add(s);
                return r;
            }
        }
        // Text that code puts in the window later (messages, counters...) is translated the moment it shows up.
        public static void Watch(object el)
        {
            System.Windows.DependencyProperty dp;
            if (el is System.Windows.Controls.TextBlock) dp = System.Windows.Controls.TextBlock.TextProperty;
            else if (el is System.Windows.Controls.Primitives.ButtonBase) dp = System.Windows.Controls.ContentControl.ContentProperty;
            else return;
            var o = (System.Windows.DependencyObject)el;
            EventHandler h = delegate { var v = o.GetValue(dp) as string; if (v == null) return; var t = T(v); if (t != v) o.SetValue(dp, t); };
            System.ComponentModel.DependencyPropertyDescriptor.FromProperty(dp, el.GetType()).AddValueChanged(el, h);
        }
    }

    public class Chip
    {
        string text; public string Text { get { return Lang.T(text); } set { text = value; } }
        public string Glyph { get; set; }
        public object Brush { get; set; }
    }

    public class AppRow : Notify
    {
        public string Name { get; set; }
        string title;   // the name you gave it, if you renamed it
        public string Title { get { return string.IsNullOrEmpty(title) ? Name : title; } set { title = value; N("Title"); N("Initial"); } }
        string detail; public string Detail { get { return Lang.T(detail); } set { detail = value; } }
        public string Group { get; set; }
        public List<Chip> Chips { get; set; }
        public object Data { get; set; }
        object icon;
        public object Icon { get { return icon; } set { icon = value; N("Icon"); N("HasIcon"); } }
        public bool HasIcon { get { return icon != null; } }
        public string Initial { get { return string.IsNullOrEmpty(Title) ? "?" : Title.Substring(0, 1).ToUpper(); } }
        public bool Locked { get; set; }
        public bool CanToggle { get { return !Locked; } }

        bool selected;
        public bool Selected { get { return selected; } set { if (selected != value) { selected = value; N("Selected"); } } }

        double ram;
        public double RamMB { get { return ram; } set { ram = value; N("RamMB"); N("RamText"); } }
        public string RamText { get { return ram >= 1000 ? (ram / 1024).ToString("0.0") + " GB" : ram.ToString("0") + " MB"; } }

        double cpu;
        public double Cpu { get { return cpu; } set { cpu = value; N("Cpu"); N("CpuText"); } }
        public string CpuText { get { return cpu < 0.05 ? "0%" : cpu.ToString("0.#") + "%"; } }

        double bar;
        public double BarWidth { get { return bar; } set { bar = value; N("BarWidth"); } }
    }

    public class RuleRow : Notify
    {
        public string Name { get; set; }
        string why; public string Why { get { return Lang.T(why); } set { why = value; } }
        string type;
        public string Type { get { return type; } set { type = value; N("Type"); N("IsSuggest"); N("IsAsk"); N("IsKeep"); } }
        public bool IsSuggest { get { return type == "suggest"; } set { if (value) Type = "suggest"; } }
        public bool IsAsk { get { return type == "ask"; } set { if (value) Type = "ask"; } }
        public bool IsKeep { get { return type == "keep"; } set { if (value) Type = "keep"; } }
    }

    // General-purpose row for the Games, Cleanup, Health and theme lists.
    public class Item : Notify
    {
        string title, sub, detail, extra, badge, glyph, action;
        object brush, brush2, image;
        bool selected, flag;
        double number;
        public string Title  { get { return title;  } set { title = value;  N("Title"); N("TitleT"); N("Initial"); } }
        public string TitleT { get { return Lang.T(title); } }   // for our own words. Names of games and files use Title
        public string Sub    { get { return Lang.T(sub);    } set { sub = value;    N("Sub"); } }
        public string Detail { get { return Lang.T(detail); } set { detail = value; N("Detail"); N("HasDetail"); } }
        public string Extra  { get { return Lang.T(extra);  } set { extra = value;  N("Extra"); } }
        public string Badge  { get { return Lang.T(badge);  } set { badge = value;  N("Badge"); N("HasBadge"); } }
        public string Glyph  { get { return glyph;  } set { glyph = value;  N("Glyph"); } }
        public string Action { get { return Lang.T(action); } set { action = value; N("Action"); N("HasAction"); } }
        public object Brush  { get { return brush;  } set { brush = value;  N("Brush"); } }
        public object Brush2 { get { return brush2; } set { brush2 = value; N("Brush2"); } }
        // Thumb = a picture file that is only opened when its row shows up on screen
        static object LoadThumb(string file)
        {
            try
            {
                var b = new System.Windows.Media.Imaging.BitmapImage(); b.BeginInit();
                b.CacheOption = System.Windows.Media.Imaging.BitmapCacheOption.OnLoad; b.DecodePixelWidth = 120;
                b.UriSource = new Uri(file); b.EndInit(); b.Freeze(); return b;
            }
            catch { return null; }
        }
        public string Thumb { get; set; }
        public object Image  { get { if (image == null && Thumb != null) { var f = Thumb; Thumb = null; image = LoadThumb(f); } return image; } set { image = value; N("Image"); N("HasImage"); } }
        public bool Selected { get { return selected; } set { if (selected != value) { selected = value; N("Selected"); } } }
        public bool Flag     { get { return flag;   } set { flag = value;   N("Flag"); } }
        public double Number { get { return number; } set { number = value; N("Number"); } }
        public bool HasDetail { get { return !string.IsNullOrEmpty(detail); } }
        public bool HasBadge  { get { return !string.IsNullOrEmpty(badge); } }
        public bool HasAction { get { return !string.IsNullOrEmpty(action); } }
        public bool HasImage  { get { return image != null; } }
        public string Initial { get { return string.IsNullOrEmpty(title) ? "?" : title.Substring(0, 1).ToUpper(); } }
        public string Key { get; set; }
        public string Path { get; set; }
        public string Group { get; set; }
        public string Real { get; set; }    // the game's own name, also after you rename it
        public string Cover { get; set; }   // the launcher's cover picture
        public bool Own { get; set; }       // a game you added yourself
        public long Bytes { get; set; }
        public object Data { get; set; }
    }

    // Refresh rate of the main screen: what it runs at now, and the most it can do at this resolution.
    public static class Screen
    {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct DEVMODE
        {
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
            public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra; public int dmFields;
            public int dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
            public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
            public short dmLogPixels; public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
            public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
        }
        [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string dev, int mode, ref DEVMODE dm);
        public static int[] Refresh()
        {
            var cur = new DEVMODE(); cur.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
            if (!EnumDisplaySettingsW(null, -1, ref cur)) return new[] { 0, 0 };
            int best = cur.dmDisplayFrequency;
            var m = new DEVMODE(); m.dmSize = cur.dmSize;
            for (int i = 0; EnumDisplaySettingsW(null, i, ref m); i++)
                if (m.dmPelsWidth == cur.dmPelsWidth && m.dmPelsHeight == cur.dmPelsHeight && m.dmDisplayFrequency > best) best = m.dmDisplayFrequency;
            return new[] { cur.dmDisplayFrequency, best };
        }
    }

    public static class Hotkey
    {
        [DllImport("user32.dll")] public static extern bool RegisterHotKey(IntPtr hWnd, int id, uint mods, uint vk);
        [DllImport("user32.dll")] public static extern bool UnregisterHotKey(IntPtr hWnd, int id);
    }

    public static class Overlay
    {
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
        [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
        // Lets the mouse grab the overlay while you're moving it, and ignore it again after.
        public static void SetClickThrough(IntPtr h, bool on)
        {
            int ex = GetWindowLong(h, -20);
            SetWindowLong(h, -20, on ? ex | 0x20 : ex & ~0x20);
        }
        // Makes a window ignore the mouse and stay out of Alt+Tab, so it never gets in a game's way.
        public static void MakeClickThrough(IntPtr h)
        {
            const int GWL_EXSTYLE = -20, WS_EX_TRANSPARENT = 0x20, WS_EX_TOOLWINDOW = 0x80, WS_EX_NOACTIVATE = 0x08000000, WS_EX_LAYERED = 0x80000;
            SetWindowLong(h, GWL_EXSTYLE, GetWindowLong(h, GWL_EXSTYLE) | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED);
        }
    }

    // ------------------------------------------------------------------ see-through glass window (Windows 11)
    public static class Glass
    {
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int value, int size);
        [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
        [DllImport("user32.dll")] static extern int SetWindowLong(IntPtr h, int i, int v);
        public static bool Set(IntPtr h, bool on, bool dark)
        {
            int d = dark ? 1 : 0, kind = on ? 3 : 1;   // 3 = blurred desktop behind the window, 1 = nothing
            DwmSetWindowAttribute(h, 20, ref d, 4);
            int style = GetWindowLong(h, -16);         // Windows would draw its own X button under ours
            SetWindowLong(h, -16, on ? style & ~0x80000 : style | 0x80000);
            return DwmSetWindowAttribute(h, 38, ref kind, 4) == 0;
        }
    }

    // ------------------------------------------------------------------ little sounds, made on the spot (no sound files)
    public static class Chime
    {
        static System.Media.SoundPlayer player;   // kept, so it isn't cleaned up while playing
        public static byte[] Make(double[] notes, int ms, bool arcade, double volume)
        {
            const int Rate = 44100; int per = Rate * ms / 1000, tail = arcade ? 0 : Rate / 4, total = per * notes.Length + tail;
            var mix = new double[total];
            for (int n = 0; n < notes.Length; n++)
            {
                int len = arcade ? per : per + tail;
                for (int i = 0; i < len; i++)
                {
                    double t = (double)i / Rate, w = 2 * Math.PI * notes[n] * t, v;
                    if (arcade) v = (Math.Sin(w) >= 0 ? 0.35 : -0.35) * (1.0 - 0.6 * i / len) * Math.Min(1.0, (len - i) / 200.0);
                    else v = (0.7 * Math.Sin(w) + 0.2 * Math.Sin(2 * w) * Math.Exp(-9 * t)) * Math.Exp(-7 * t) * Math.Min(1.0, (len - i) / 800.0);
                    mix[n * per + i] += v * Math.Min(1.0, i / 120.0);
                }
            }
            var ms2 = new System.IO.MemoryStream(); var w2 = new System.IO.BinaryWriter(ms2);
            w2.Write(System.Text.Encoding.ASCII.GetBytes("RIFF")); w2.Write(36 + total * 2); w2.Write(System.Text.Encoding.ASCII.GetBytes("WAVEfmt "));
            w2.Write(16); w2.Write((short)1); w2.Write((short)1); w2.Write(Rate); w2.Write(Rate * 2); w2.Write((short)2); w2.Write((short)16);
            w2.Write(System.Text.Encoding.ASCII.GetBytes("data")); w2.Write(total * 2);
            foreach (var s in mix) w2.Write((short)(Math.Max(-1, Math.Min(1, s * volume)) * 32000));
            w2.Flush(); return ms2.ToArray();
        }
        public static void Play(double[] notes, int ms, bool arcade, double volume)
        {
            player = new System.Media.SoundPlayer(new System.IO.MemoryStream(Make(notes, ms, arcade, volume)));
            player.Play();
        }
    }

    // ------------------------------------------------------------------ Discord status
    // Talks to the Discord app on this PC (never the internet) on its own thread, and tries again every 15 s if Discord isn't open.
    public class DiscordStatus
    {
        readonly string appId, pipeName; readonly object gate = new object();
        readonly System.Threading.AutoResetEvent wake = new System.Threading.AutoResetEvent(false);
        string wanted, sent; volatile bool stop; volatile bool connected; System.IO.Pipes.NamedPipeClientStream pipe;
        public bool Connected { get { return connected; } }
        public DiscordStatus(string appId, string pipeName)
        {
            this.appId = appId; this.pipeName = pipeName; wanted = Activity(null, null, 0);
            var t = new System.Threading.Thread(Run); t.IsBackground = true; t.Name = "Headroom Discord"; t.Start();
        }
        static string Q(string s)
        {
            if (s.Length > 120) s = s.Substring(0, 120);
            var b = new System.Text.StringBuilder("\"");
            foreach (char ch in s) { if (ch == '"' || ch == '\\') b.Append('\\').Append(ch); else if (ch < 32) b.Append(' '); else b.Append(ch); }
            return b.Append('"').ToString();
        }
        static string Activity(string details, string state, long start)
        {
            if (string.IsNullOrEmpty(details)) return "null";
            if (details.Length < 2) details += " ";
            var s = "{\"details\":" + Q(details);
            if (!string.IsNullOrEmpty(state) && state.Length > 1) s += ",\"state\":" + Q(state);
            if (start > 0) s += ",\"timestamps\":{\"start\":" + start + "}";
            return s + "}";
        }
        public void Set(string details, string state, long start) { lock (gate) wanted = Activity(details, state, start); wake.Set(); }
        public void Close() { stop = true; wake.Set(); try { var p = pipe; if (p != null) p.Dispose(); } catch { } }
        static void Send(System.IO.Stream p, int op, string json)
        {
            var body = System.Text.Encoding.UTF8.GetBytes(json); var buf = new byte[8 + body.Length];
            BitConverter.GetBytes(op).CopyTo(buf, 0); BitConverter.GetBytes(body.Length).CopyTo(buf, 4); body.CopyTo(buf, 8);
            p.Write(buf, 0, buf.Length); p.Flush();
        }
        static byte[] ReadExactly(System.IO.Stream p, int n)
        {
            var b = new byte[n]; int got = 0;
            while (got < n) { int r = p.Read(b, got, n - got); if (r <= 0) throw new System.IO.EndOfStreamException(); got += r; }
            return b;
        }
        static void Receive(System.IO.Stream p)
        {
            var head = ReadExactly(p, 8); int op = BitConverter.ToInt32(head, 0), len = BitConverter.ToInt32(head, 4);
            if (len < 0 || len > 1 << 20) throw new System.IO.InvalidDataException();
            ReadExactly(p, len);
            if (op == 2) throw new System.IO.EndOfStreamException();   // Discord said goodbye
        }
        void Run()
        {
            int pid = System.Diagnostics.Process.GetCurrentProcess().Id;
            while (!stop)
            {
                try
                {
                    using (pipe = new System.IO.Pipes.NamedPipeClientStream(".", pipeName, System.IO.Pipes.PipeDirection.InOut))
                    {
                        pipe.Connect(500);
                        Send(pipe, 0, "{\"v\":1,\"client_id\":" + Q(appId) + "}"); Receive(pipe);
                        connected = true; sent = null;
                        while (!stop)
                        {
                            string now; lock (gate) now = wanted;
                            if (now != sent)
                            {
                                Send(pipe, 1, "{\"cmd\":\"SET_ACTIVITY\",\"args\":{\"pid\":" + pid + ",\"activity\":" + now + "},\"nonce\":\"" + Guid.NewGuid().ToString("N") + "\"}");
                                Receive(pipe); sent = now;
                            }
                            wake.WaitOne(15000);
                            if (!pipe.IsConnected) break;
                        }
                    }
                }
                catch { }
                connected = false;
                if (!stop) wake.WaitOne(15000);
            }
        }
    }

    public class BloatRow : Notify
    {
        public string Name { get; set; }
        string about; public string About { get { return Lang.T(about); } set { about = value; } }
        public string Risk { get; set; }
        public string Package { get; set; }
        public string Family { get; set; }
        public string RiskText { get { return Lang.T(Risk == "safe" ? "Safe to remove" : "Think twice"); } }
        public object RiskBrush { get; set; }
        public object Icon { get; set; }
        public bool HasIcon { get { return Icon != null; } }
        public string Initial { get { return string.IsNullOrEmpty(Name) ? "?" : Name.Substring(0, 1).ToUpper(); } }
        bool selected;
        public bool Selected { get { return selected; } set { if (selected != value) { selected = value; N("Selected"); } } }
    }

    public class MemRow
    {
        public string Name { get; set; }
        public string Kind { get; set; }
        string kindText; public string KindText { get { return Lang.T(kindText); } set { kindText = value; } }
    }

    // ------------------------------------------------------------------ benchmark (Share my PC score)
    public static class Bench
    {
        public static double Sink;
        const int Block = 20000;

        // integer + floating point work for a fixed time; returns how many blocks were done
        static long Work(int ms)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            ulong x = 88172645463325252UL; double d = 1.0; long n = 0;
            while (sw.ElapsedMilliseconds < ms)
            {
                for (int i = 0; i < Block; i++)
                {
                    x ^= x << 13; x ^= x >> 7; x ^= x << 17;
                    d = d * 0.9999999 + (x & 1023) * 1e-7;
                }
                n++;
            }
            Sink += d + x;
            return n;
        }

        // millions of steps per second on one core
        public static double CpuSingle(int ms) { return Work(ms) * (double)Block / ms / 1000.0; }

        // millions of steps per second on all cores together
        public static double CpuMulti(int ms)
        {
            int t = Environment.ProcessorCount;
            long[] r = new long[t];
            var th = new System.Threading.Thread[t];
            for (int i = 0; i < t; i++) { int k = i; th[i] = new System.Threading.Thread(() => { r[k] = Work(ms); }); th[i].IsBackground = true; th[i].Start(); }
            foreach (var h in th) h.Join();
            long s = 0; foreach (var v in r) s += v;
            return s * (double)Block / ms / 1000.0;
        }

        // memory copy speed in GB/s (read + write)
        public static double Memory(int ms)
        {
            int size = 64 * 1024 * 1024;
            var a = new byte[size]; var b = new byte[size];
            for (int i = 0; i < size; i += 4096) { a[i] = 1; b[i] = 1; }
            var sw = System.Diagnostics.Stopwatch.StartNew(); long bytes = 0;
            while (sw.ElapsedMilliseconds < ms) { Buffer.BlockCopy(a, 0, b, 0, size); bytes += size; }
            return bytes * 2.0 / 1e9 / sw.Elapsed.TotalSeconds;
        }
    }
}
