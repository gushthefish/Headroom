// Headroom.exe - runs Headroom.ps1 inside this program (no console window).
// The scripts are built in and unpacked to %LOCALAPPDATA%\Headroom, where settings are kept.
using System;
using System.IO;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;
using System.Management.Automation;
using System.Management.Automation.Runspaces;

[assembly: AssemblyTitle("Headroom")]
[assembly: AssemblyProduct("Headroom")]
[assembly: AssemblyDescription("Frees up memory and CPU, and boosts your games")]
[assembly: AssemblyVersion("2.1.0.0")]
[assembly: AssemblyFileVersion("2.1.0.0")]

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        bool isNew;
        using (var single = new Mutex(true, "Local\\HeadroomApp", out isNew))
        {
            bool updated = Array.IndexOf(args, "--updated") >= 0;
            if (!isNew && updated)
            {
                // Just updated: wait for the old version to finish closing.
                try { isNew = single.WaitOne(20000); } catch (AbandonedMutexException) { isNew = true; }
            }
            if (!isNew)
            {
                // Already running (maybe in the tray): ask it to show its window.
                try { EventWaitHandle.OpenExisting("Local\\HeadroomShow").Set(); } catch { }
                return 0;
            }
            try { return Run(Array.IndexOf(args, "--tray") >= 0); }
            catch (Exception ex)
            {
                MessageBox.Show("Headroom couldn't start:\n\n" + ex.Message, "Headroom", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
        }
    }

    static int Run(bool tray)
    {
        string dataDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Headroom");
        Directory.CreateDirectory(dataDir);

        // Program files are refreshed every launch; your settings are only created once.
        Unpack("Headroom.ps1", dataDir, true);
        Unpack("Headroom.xaml", dataDir, true);
        Unpack("Native.cs", dataDir, true);
        Unpack("Headroom.Features.ps1", dataDir, true);
        Unpack("bloatware.json", dataDir, true);
        Unpack("headroom-config.json", dataDir, false);

        Environment.SetEnvironmentVariable("HEADROOM_EXE", Application.ExecutablePath);
        Environment.SetEnvironmentVariable("HEADROOM_VERSION", Assembly.GetExecutingAssembly().GetName().Version.ToString(3));
        // Leftover from the last update
        try { string old = Application.ExecutablePath + ".old"; if (File.Exists(old)) File.Delete(old); } catch { }

        var iss = InitialSessionState.CreateDefault();
        iss.ExecutionPolicy = Microsoft.PowerShell.ExecutionPolicy.Bypass;
        using (Runspace rs = RunspaceFactory.CreateRunspace(iss))
        {
            rs.ApartmentState = ApartmentState.STA;
            rs.ThreadOptions = PSThreadOptions.UseCurrentThread;
            rs.Open();
            using (PowerShell ps = PowerShell.Create())
            {
                ps.Runspace = rs;
                ps.AddCommand(Path.Combine(dataDir, "Headroom.ps1"));
                if (tray) ps.AddParameter("Tray");
                ps.Invoke();
                if (ps.HadErrors && ps.Streams.Error.Count > 0)
                {
                    var sb = new StringBuilder();
                    foreach (var e in ps.Streams.Error) sb.AppendLine(e.ToString());
                    MessageBox.Show("Headroom hit an error:\n\n" + sb, "Headroom", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return 1;
                }
            }
        }
        return 0;
    }

    static void Unpack(string name, string dir, bool overwrite)
    {
        string target = Path.Combine(dir, name);
        if (!overwrite && File.Exists(target)) return;
        using (Stream s = Assembly.GetExecutingAssembly().GetManifestResourceStream(name))
        {
            if (s == null) throw new FileNotFoundException("Missing built-in file " + name);
            using (var f = File.Create(target)) s.CopyTo(f);
        }
    }
}
