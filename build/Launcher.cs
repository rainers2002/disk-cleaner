// Launcher.cs - thin native host for Disk Cleaner.
// Runs DiskCleaner.ps1 directly from the application folder using the built-in
// Windows PowerShell (.NET) engine, with no file extraction or hidden child processes.
using System;
using System.IO;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Disk Cleaner")]
[assembly: AssemblyProduct("Disk Cleaner")]
[assembly: AssemblyDescription("Finds what fills your disk and cleans only what you choose.")]
[assembly: AssemblyVersion("1.1.0.0")]
[assembly: AssemblyFileVersion("1.1.0.0")]

static class Program
{
    [STAThread]
    static int Main(string[] args)
    {
        try
        {
            string exePath = Assembly.GetExecutingAssembly().Location;
            string dir = Path.GetDirectoryName(exePath);
            string entry = Path.Combine(dir, "DiskCleaner.ps1");

            if (!File.Exists(entry))
            {
                MessageBox.Show(
                    "Missing DiskCleaner.ps1 in:\n" + dir + "\n\nPlease extract all files from Disk Cleaner.zip into the same folder before running Disk Cleaner.exe.",
                    "Disk Cleaner", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }

            Environment.CurrentDirectory = dir;
            Environment.SetEnvironmentVariable("DISKCLEANER_EXE", exePath);

            InitialSessionState iss = InitialSessionState.CreateDefault();
            iss.AuthorizationManager = new AuthorizationManager("DiskCleaner");
            iss.ApartmentState = ApartmentState.STA;
            iss.ThreadOptions = PSThreadOptions.UseCurrentThread;

            using (Runspace rs = RunspaceFactory.CreateRunspace(iss))
            {
                rs.Open();
                using (PowerShell ps = PowerShell.Create())
                {
                    ps.Runspace = rs;
                    ps.AddCommand(entry);
                    for (int i = 0; i < args.Length; i++)
                    {
                        string a = args[i];
                        if (a.StartsWith("-") && a.Length > 1)
                        {
                            string name = a.Substring(1);
                            if (i + 1 < args.Length && !args[i + 1].StartsWith("-"))
                            {
                                ps.AddParameter(name, args[++i]);
                            }
                            else
                            {
                                ps.AddParameter(name, true);
                            }
                        }
                    }

                    var results = ps.Invoke();
                    if (args.Length > 0)
                    {
                        string root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "DiskCleaner");
                        Directory.CreateDirectory(root);
                        var sb = new StringBuilder();
                        foreach (PSObject o in results) if (o != null) sb.AppendLine(o.ToString());
                        if (ps.HadErrors)
                        {
                            foreach (ErrorRecord er in ps.Streams.Error) sb.AppendLine(er.ToString());
                        }
                        File.WriteAllText(Path.Combine(root, "launcher-test.txt"), sb.ToString());
                        return ps.HadErrors ? 1 : 0;
                    }

                    if (ps.HadErrors)
                    {
                        var sb = new StringBuilder();
                        foreach (ErrorRecord er in ps.Streams.Error) sb.AppendLine(er.ToString());
                        MessageBox.Show("Disk Cleaner hit an error.\n\n" + sb.ToString(), "Disk Cleaner", MessageBoxButtons.OK, MessageBoxIcon.Error);
                        return 1;
                    }
                    return 0;
                }
            }
        }
        catch (Exception e)
        {
            MessageBox.Show("Disk Cleaner could not start.\n\n" + e.Message, "Disk Cleaner", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
