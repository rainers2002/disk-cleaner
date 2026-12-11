// FastScan.cs - read-only, fast folder-size scanner used by Disk Cleaner.
// One pass over the drive builds a flat list of folders (parent index + subtree totals),
// remembers big files, and offers lookups the rule engine needs.
using System;
using System.IO;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace DiskCleaner
{
    public class Node
    {
        public string Path; public string Name; public int Parent; public int Depth;
        public long Own; public long Total; public long Files; public DateTime Newest;
    }

    public class BigFile { public string Path; public long Size; public DateTime LastWrite; }

    // One thing the app offers to clean. Selected/Status notify the window when they change.
    public class Candidate : System.ComponentModel.INotifyPropertyChanged
    {
        public event System.ComponentModel.PropertyChangedEventHandler PropertyChanged;
        void On(string n) { var h = PropertyChanged; if (h != null) h(this, new System.ComponentModel.PropertyChangedEventArgs(n)); }
        bool sel; string status = "";
        public int Id { get; set; }
        public bool Selected { get { return sel; } set { if (sel != value) { sel = value; On("Selected"); } } }
        public string Category { get; set; }
        public string Title { get; set; }
        public string[] Paths { get; set; }
        public long Bytes { get; set; }
        public string Safety { get; set; }          // safe | likely | review
        public string Action { get; set; }
        public bool Admin { get; set; }
        public string[] Close { get; set; }         // process names that must not be running
        public string AppRoot { get; set; }         // no process may run from inside this folder
        public string LastUsed { get; set; }
        public string Reason { get; set; }
        public string Command { get; set; }
        public bool AllowInProject { get; set; }    // dev artifacts may live inside code projects
        public string Status { get { return status; } set { status = value; On("Status"); On("SubLine"); } }
        // Second line under the title in the lists: the result once cleaned, otherwise when it was last used.
        public string SubLine { get { return string.IsNullOrEmpty(status) ? (LastUsed ?? "") : status; } }
        public string SizeText { get { return Bytes <= 0 ? "\u2014" : Fmt(Bytes); } }   // em dash: size is only known when it runs
        public string SafetyText { get { return Safety == "safe" ? "Safe" : Safety == "likely" ? "Probably safe" : "Your call"; } }
        public int SafetyRank { get { return Safety == "safe" ? 0 : Safety == "likely" ? 1 : 2; } }
        public string AdminText { get { return Admin ? "admin" : ""; } }
        public string PathsText { get { return Paths == null ? "" : string.Join(Environment.NewLine, Paths); } }
        public static string Fmt(long b)
        {
            var c = System.Globalization.CultureInfo.InvariantCulture;
            if (b >= 1073741824L) return (b / 1073741824.0).ToString("0.0", c) + " GB";
            if (b >= 1048576L) return (b / 1048576.0).ToString("0", c) + " MB";
            return (b / 1024.0).ToString("0", c) + " KB";
        }
    }

    public class ScanResult
    {
        public string Root;
        public List<Node> Nodes = new List<Node>();
        public List<BigFile> BigFiles = new List<BigFile>();
        public List<string> Denied = new List<string>();
        public double Seconds;
        Dictionary<string, int> index;
        Dictionary<int, List<int>> kids;

        void BuildIndex()
        {
            if (index != null) return;
            index = new Dictionary<string, int>(Nodes.Count, StringComparer.OrdinalIgnoreCase);
            kids = new Dictionary<int, List<int>>();
            for (int i = 0; i < Nodes.Count; i++)
            {
                index[Nodes[i].Path.TrimEnd('\\')] = i;
                int p = Nodes[i].Parent;
                if (p < 0) continue;
                List<int> l;
                if (!kids.TryGetValue(p, out l)) { l = new List<int>(); kids[p] = l; }
                l.Add(i);
            }
        }

        public Node Find(string path)
        {
            BuildIndex();
            int i;
            return index.TryGetValue(path.TrimEnd('\\'), out i) ? Nodes[i] : null;
        }

        public long SizeOf(string path) { Node n = Find(path); return n == null ? -1 : n.Total; }

        public List<Node> Children(string path)
        {
            BuildIndex();
            var res = new List<Node>();
            int i; List<int> l;
            if (index.TryGetValue(path.TrimEnd('\\'), out i) && kids.TryGetValue(i, out l))
                foreach (int k in l) res.Add(Nodes[k]);
            return res;
        }

        public List<Node> ChildrenOf(Node n) { return Children(n.Path); }

        // All folders whose own name is one of the given names (case-insensitive).
        public List<Node> FindByName(string[] names)
        {
            var set = new HashSet<string>(names, StringComparer.OrdinalIgnoreCase);
            var res = new List<Node>();
            foreach (Node n in Nodes) if (set.Contains(n.Name)) res.Add(n);
            return res;
        }

        // Biggest folders up to a depth, biggest first.
        public List<Node> TopFolders(int maxDepth, int count, long minBytes)
        {
            var res = new List<Node>();
            foreach (Node n in Nodes) if (n.Depth > 0 && n.Depth <= maxDepth && n.Total >= minBytes) res.Add(n);
            res.Sort((a, b) => b.Total.CompareTo(a.Total));
            if (res.Count > count) res.RemoveRange(count, res.Count - count);
            return res;
        }
    }

    public static class Scanner
    {
        static volatile int filesSeen;
        static volatile bool cancel;
        public static int FilesSeen { get { return filesSeen; } set { filesSeen = value; } }   // read by the UI for progress
        public static bool Cancel { get { return cancel; } set { cancel = value; } }

        const FileAttributes RecallOnDataAccess = (FileAttributes)0x400000;
        const FileAttributes RecallOnOpen = (FileAttributes)0x40000;

        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct WIN32_FIND_DATA
        {
            public uint dwFileAttributes;
            public System.Runtime.InteropServices.ComTypes.FILETIME ftCreationTime, ftLastAccessTime, ftLastWriteTime;
            public uint nFileSizeHigh, nFileSizeLow, dwReserved0, dwReserved1;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string cFileName;
            [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 14)] public string cAlternateFileName;
        }
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr FindFirstFileW(string lpFileName, out WIN32_FIND_DATA lpFindFileData);
        [DllImport("kernel32.dll")]
        static extern bool FindClose(IntPtr hFindFile);

        // Junctions and symlinks point elsewhere (skip them, or sizes are counted twice).
        // Cloud-sync folders such as OneDrive are reparse points too, but hold real data: walk those.
        public static bool IsLink(string path)
        {
            WIN32_FIND_DATA fd;
            IntPtr h = FindFirstFileW(path, out fd);
            if (h == new IntPtr(-1)) return true;
            FindClose(h);
            return (fd.dwReserved0 & 0x20000000u) != 0;
        }

        public static ScanResult Run(string root, long bigFileMin)
        {
            var sw = System.Diagnostics.Stopwatch.StartNew();
            FilesSeen = 0; Cancel = false;
            var r = new ScanResult();
            r.Root = root;
            r.Nodes.Add(new Node { Path = root, Name = root, Parent = -1, Depth = 0 });
            var stack = new Stack<int>();
            stack.Push(0);
            while (stack.Count > 0 && !Cancel)
            {
                int idx = stack.Pop();
                Node node = r.Nodes[idx];
                try
                {
                    foreach (FileSystemInfo fsi in new DirectoryInfo(node.Path).EnumerateFileSystemInfos())
                    {
                        FileAttributes a = fsi.Attributes;
                        if ((a & FileAttributes.Directory) != 0)
                        {
                            if ((a & FileAttributes.ReparsePoint) != 0 && IsLink(fsi.FullName)) continue;
                            r.Nodes.Add(new Node { Path = fsi.FullName, Name = fsi.Name, Parent = idx, Depth = node.Depth + 1 });
                            stack.Push(r.Nodes.Count - 1);
                        }
                        else
                        {
                            FilesSeen++;
                            if ((a & (RecallOnDataAccess | RecallOnOpen | FileAttributes.Offline)) != 0) continue; // cloud-only: no disk use
                            FileInfo fi = (FileInfo)fsi;
                            long len = fi.Length;
                            node.Own += len; node.Files++;
                            DateTime lw = fi.LastWriteTime;
                            if (lw > node.Newest) node.Newest = lw;
                            if (len >= bigFileMin) r.BigFiles.Add(new BigFile { Path = fi.FullName, Size = len, LastWrite = lw });
                        }
                    }
                }
                catch (Exception) { r.Denied.Add(node.Path); }
            }
            // A child always has a higher index than its parent: one reverse pass rolls totals up.
            for (int i = r.Nodes.Count - 1; i >= 0; i--)
            {
                Node n = r.Nodes[i];
                n.Total += n.Own;
                if (n.Parent >= 0)
                {
                    Node p = r.Nodes[n.Parent];
                    p.Total += n.Total; p.Files += n.Files;
                    if (n.Newest > p.Newest) p.Newest = n.Newest;
                }
            }
            r.BigFiles.Sort((x, y) => y.Size.CompareTo(x.Size));
            r.Seconds = sw.Elapsed.TotalSeconds;
            return r;
        }

        // Size of one folder or file outside a scan (used to re-measure before/after cleaning).
        public static long Measure(string path)
        {
            if (File.Exists(path)) { try { return new FileInfo(path).Length; } catch { return 0; } }
            if (!Directory.Exists(path)) return -1;
            long total = 0;
            var stack = new Stack<string>();
            stack.Push(path);
            while (stack.Count > 0)
            {
                string d = stack.Pop();
                try
                {
                    foreach (FileSystemInfo fsi in new DirectoryInfo(d).EnumerateFileSystemInfos())
                    {
                        if ((fsi.Attributes & FileAttributes.Directory) != 0)
                        {
                            if ((fsi.Attributes & FileAttributes.ReparsePoint) != 0 && IsLink(fsi.FullName)) continue;
                            stack.Push(fsi.FullName);
                        }
                        else total += ((FileInfo)fsi).Length;
                    }
                }
                catch (Exception) { }
            }
            return total;
        }
    }

    public static class NativeWindow
    {
        const int DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1 = 19;
        const int DWMWA_USE_IMMERSIVE_DARK_MODE = 20;
        const uint SWP_NOSIZE = 0x0001;
        const uint SWP_NOMOVE = 0x0002;
        const uint SWP_NOZORDER = 0x0004;
        const uint SWP_NOACTIVATE = 0x0010;
        const uint SWP_FRAMECHANGED = 0x0020;

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int attrValue, int attrSize);

        [DllImport("user32.dll")]
        static extern bool SetWindowPos(IntPtr hwnd, IntPtr hwndInsertAfter, int x, int y, int cx, int cy, uint flags);

        public static void SetDarkTitleBar(IntPtr hwnd, bool dark)
        {
            if (hwnd == IntPtr.Zero) return;
            int val = dark ? 1 : 0;
            if (DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, ref val, sizeof(int)) != 0)
            {
                DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE_BEFORE_20H1, ref val, sizeof(int));
            }
            SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
        }
    }
}
