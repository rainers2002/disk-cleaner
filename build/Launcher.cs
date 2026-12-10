// Launcher.cs - the Disk Cleaner .exe. The app's scripts are embedded in this file as resources:
// on start they are unpacked to %LOCALAPPDATA%\DiskCleaner\app\<content hash> and run with the
// PowerShell that ships with Windows, without a console window.
using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Cryptography;
using System.Windows.Forms;

[assembly: AssemblyTitle("Disk Cleaner")]
[assembly: AssemblyProduct("Disk Cleaner")]
[assembly: AssemblyDescription("Finds what fills your disk and cleans only what you choose.")]
[assembly: AssemblyVersion("1.0.0.0")]
[assembly: AssemblyFileVersion("1.0.0.0")]

static class Program
{
    static readonly string[] Files = { "DiskCleaner.ps1", "Engine.ps1", "ElevatedRunner.ps1", "FastScan.cs", "Theme.xaml", "README.md", "DiskCleaner.ico" };

    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            Assembly asm = Assembly.GetExecutingAssembly();

            // Folder name = hash of the embedded files, so a new version never mixes with an old one.
            byte[] all;
            using (var ms = new MemoryStream())
            {
                foreach (string n in Files) using (Stream s = Open(asm, n)) s.CopyTo(ms);
                all = ms.ToArray();
            }
            string hash;
            using (var sha = SHA256.Create()) hash = BitConverter.ToString(sha.ComputeHash(all)).Replace("-", "").Substring(0, 12);
            string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DiskCleaner");
            string dir = Path.Combine(root, "app", hash);
            Directory.CreateDirectory(dir);
            // Always rewrite the files, so a changed or damaged copy on disk is never run.
            foreach (string n in Files)
                using (Stream s = Open(asm, n))
                using (FileStream f = File.Create(Path.Combine(dir, n))) s.CopyTo(f);

            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
            string extra = args.Length > 0 ? " " + string.Join(" ", args) : "";   // e.g. -SelfTest
            var psi = new ProcessStartInfo(ps, "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File \"" +
                                               Path.Combine(dir, "DiskCleaner.ps1") + "\"" + extra);
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            psi.WorkingDirectory = dir;
            psi.EnvironmentVariables["DISKCLEANER_EXE"] = Application.ExecutablePath;

            if (args.Length == 0) { Process.Start(psi); return 0; }

            // With arguments (used for testing): wait and save what the script printed.
            psi.RedirectStandardOutput = true;
            psi.RedirectStandardError = true;
            using (Process p = Process.Start(psi))
            {
                string output = p.StandardOutput.ReadToEnd() + p.StandardError.ReadToEnd();
                p.WaitForExit();
                File.WriteAllText(Path.Combine(root, "launcher-test.txt"), output);
                return p.ExitCode;
            }
        }
        catch (Exception e)
        {
            MessageBox.Show("Disk Cleaner could not start.\n\n" + e.Message, "Disk Cleaner", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    static Stream Open(Assembly asm, string name)
    {
        Stream s = asm.GetManifestResourceStream(name);
        if (s == null) throw new FileNotFoundException("Missing part of the app: " + name);
        return s;
    }
}
