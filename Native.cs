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

    public class Chip
    {
        public string Text { get; set; }
        public string Glyph { get; set; }
        public object Brush { get; set; }
    }

    public class AppRow : Notify
    {
        public string Name { get; set; }
        public string Detail { get; set; }
        public string Group { get; set; }
        public List<Chip> Chips { get; set; }
        public object Data { get; set; }
        object icon;
        public object Icon { get { return icon; } set { icon = value; N("Icon"); N("HasIcon"); } }
        public bool HasIcon { get { return icon != null; } }
        public string Initial { get { return string.IsNullOrEmpty(Name) ? "?" : Name.Substring(0, 1).ToUpper(); } }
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
        public string Why { get; set; }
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
        public string Title  { get { return title;  } set { title = value;  N("Title"); N("Initial"); } }
        public string Sub    { get { return sub;    } set { sub = value;    N("Sub"); } }
        public string Detail { get { return detail; } set { detail = value; N("Detail"); N("HasDetail"); } }
        public string Extra  { get { return extra;  } set { extra = value;  N("Extra"); } }
        public string Badge  { get { return badge;  } set { badge = value;  N("Badge"); N("HasBadge"); } }
        public string Glyph  { get { return glyph;  } set { glyph = value;  N("Glyph"); } }
        public string Action { get { return action; } set { action = value; N("Action"); N("HasAction"); } }
        public object Brush  { get { return brush;  } set { brush = value;  N("Brush"); } }
        public object Brush2 { get { return brush2; } set { brush2 = value; N("Brush2"); } }
        public object Image  { get { return image;  } set { image = value;  N("Image"); N("HasImage"); } }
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
        public long Bytes { get; set; }
        public object Data { get; set; }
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
        // Makes a window ignore the mouse and stay out of Alt+Tab, so it never gets in a game's way.
        public static void MakeClickThrough(IntPtr h)
        {
            const int GWL_EXSTYLE = -20, WS_EX_TRANSPARENT = 0x20, WS_EX_TOOLWINDOW = 0x80, WS_EX_NOACTIVATE = 0x08000000, WS_EX_LAYERED = 0x80000;
            SetWindowLong(h, GWL_EXSTYLE, GetWindowLong(h, GWL_EXSTYLE) | WS_EX_TRANSPARENT | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED);
        }
    }

    public class BloatRow : Notify
    {
        public string Name { get; set; }
        public string About { get; set; }
        public string Risk { get; set; }
        public string Package { get; set; }
        public string Family { get; set; }
        public string RiskText { get { return Risk == "safe" ? "Safe to remove" : "Think twice"; } }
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
        public string KindText { get; set; }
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
