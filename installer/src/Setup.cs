// Juno StackOverflowGuard - one-click setup (single-file WinExe, .NET Framework 4.x).
// Build: see build.ps1 (embeds the 8 guard files as managed resources + Res.Manifest).
// Behaviour: validate embedded files -> stop the guard running from the target folder only
// -> atomically write the 8 files (backups/, state.json, guard.log are preserved) -> write the
// Startup autostart entry -> start the hidden guard -> verify with the read-only -Status check.
// It never touches the editor craft, the ISD craft, GameState.xml or Settings.xml.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Management;
using System.Reflection;
using System.Security.Cryptography;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows.Forms;

namespace JunoStackOverflowGuardSetup
{
    internal sealed class SetupException : Exception
    {
        public SetupException(string message) : base(message) { }
    }

    internal sealed class Options
    {
        public string UserData = null;
        public string InstallDir = null;
        public string StartupDir = null;
        public string ResultFile = null;
        public bool Silent = false;
        public bool NoStart = false;
        public bool NoAutostart = false;
        public bool Help = false;
        public bool SelfCheck = false;
    }

    internal sealed class ProcInfo
    {
        public int Pid;
        public string CommandLine;
    }

    internal sealed class EmbeddedFile
    {
        public string Resource;
        public string Name;
        public string Sha256;
        public long Size;
        public byte[] Bytes;
    }

    internal sealed class StatusResult
    {
        public bool Ok;
        public string Output;
        public string Detail;
    }

    internal static class Util
    {
        private static readonly UTF8Encoding Utf8NoBom = new UTF8Encoding(false);

        public static string Sha256Hex(byte[] bytes)
        {
            using (SHA256 sha = SHA256.Create())
            {
                return Hex(sha.ComputeHash(bytes));
            }
        }

        public static string Sha256HexFile(string path)
        {
            using (FileStream fs = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            {
                using (SHA256 sha = SHA256.Create())
                {
                    return Hex(sha.ComputeHash(fs));
                }
            }
        }

        private static string Hex(byte[] hash)
        {
            StringBuilder sb = new StringBuilder(hash.Length * 2);
            for (int i = 0; i < hash.Length; i++) sb.Append(hash[i].ToString("x2"));
            return sb.ToString();
        }

        public static string NormalizePath(string path)
        {
            string p = (path ?? "").Trim();
            if (p.Length == 0) throw new ArgumentException("empty path");
            string full = Path.GetFullPath(p);
            if (full.Length > 3) full = full.TrimEnd('\\', '/');
            return full;
        }

        public static string GetDefaultUserData()
        {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (string.IsNullOrEmpty(home)) home = Environment.GetEnvironmentVariable("USERPROFILE") ?? "";
            string p = Path.Combine(home, "AppData", "LocalLow", "Jundroo", "SimpleRockets 2");
            if (Directory.Exists(p)) return NormalizePath(p);
            string lad = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!string.IsNullOrEmpty(lad))
            {
                try
                {
                    string parent = Path.GetDirectoryName(lad);
                    if (!string.IsNullOrEmpty(parent))
                    {
                        string p2 = Path.Combine(parent, "LocalLow", "Jundroo", "SimpleRockets 2");
                        if (Directory.Exists(p2)) return NormalizePath(p2);
                    }
                }
                catch { }
            }
            return NormalizePath(p);
        }

        public static string GetDefaultStartupDir()
        {
            string s = Environment.GetFolderPath(Environment.SpecialFolder.Startup);
            if (string.IsNullOrEmpty(s))
            {
                s = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Microsoft", "Windows", "Start Menu", "Programs", "Startup");
            }
            return NormalizePath(s);
        }

        public static void AtomicWrite(string dest, byte[] bytes)
        {
            string dir = Path.GetDirectoryName(dest);
            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
            string tmp = dest + ".setup-tmp-" + Guid.NewGuid().ToString("N").Substring(0, 8);
            File.WriteAllBytes(tmp, bytes);
            try
            {
                if (File.Exists(dest)) File.Replace(tmp, dest, null, true);
                else File.Move(tmp, dest);
            }
            catch
            {
                try { if (File.Exists(tmp)) File.Delete(tmp); } catch { }
                throw;
            }
        }

        // Byte-identical to what install.ps1 writes for the Startup entry (real Startup file
        // sha256 c4e660ad... for the default install folder). Non-ASCII paths use UTF-16LE+BOM
        // just like install.ps1 does.
        public static byte[] BuildStartupVbsBytes(string installDir)
        {
            string[] lines = new string[] {
                "' Juno StackOverflowGuard - autostart entry (installed by install.ps1).",
                "' Starts the hidden guard at logon. Delete this file (or run uninstall.ps1) to disable autostart.",
                "Option Explicit",
                "Dim sh",
                "Set sh = CreateObject(\"WScript.Shell\")",
                "sh.Run \"wscript.exe \"\"" + installDir + "\\StartGuard.vbs\"\"\", 0, False"
            };
            string text = string.Join("\r\n", lines);
            bool ascii = true;
            foreach (char c in text) { if (c > 0x7F) { ascii = false; break; } }
            if (ascii) return Encoding.ASCII.GetBytes(text);
            byte[] body = Encoding.Unicode.GetBytes(text);
            byte[] bom = new byte[] { 0xFF, 0xFE };
            return bom.Concat(body).ToArray();
        }

        public static string OneLine(string s)
        {
            if (s == null) return "";
            string t = s.Replace("\r\n", " | ").Replace("\r", " ").Replace("\n", " | ");
            if (t.Length > 400) t = t.Substring(0, 400) + "...";
            return t;
        }

        public static string QuoteForLog(string s)
        {
            if (s == null) return "\"\"";
            return "\"" + s.Replace("\"", "'") + "\"";
        }

        public static string JoinArgs(Options o)
        {
            List<string> parts = new List<string>();
            if (!string.IsNullOrEmpty(o.UserData)) parts.Add("--user-data=" + QuoteForLog(o.UserData));
            if (!string.IsNullOrEmpty(o.InstallDir)) parts.Add("--install-dir=" + QuoteForLog(o.InstallDir));
            if (!string.IsNullOrEmpty(o.StartupDir)) parts.Add("--startup-dir=" + QuoteForLog(o.StartupDir));
            if (!string.IsNullOrEmpty(o.ResultFile)) parts.Add("--result-file=" + QuoteForLog(o.ResultFile));
            if (o.Silent) parts.Add("--silent");
            if (o.NoStart) parts.Add("--no-start");
            if (o.NoAutostart) parts.Add("--no-autostart");
            if (o.SelfCheck) parts.Add("--self-check");
            if (o.Help) parts.Add("--help");
            return parts.Count == 0 ? "(none)" : string.Join(" ", parts.ToArray());
        }
    }

    internal static class Program
    {
        public const string Version = "1.0.0";
        public const string Title = "Juno StackOverflowGuard — 朱诺栈溢出守护 · 一键安装 / One-click Setup";

        internal static readonly string[] FileNames = new string[] {
            "StackOverflowGuard.ps1",
            "StackOverflowGuard.config.json",
            "Wasp 3.1.xml",
            "StartGuard.vbs",
            "install.ps1",
            "uninstall.ps1",
            "uninstall.cmd",
            "README.md"
        };

        private static readonly Dictionary<string, string> ResourceMap = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase) {
            { "StackOverflowGuard.ps1", "Res.StackOverflowGuard.ps1" },
            { "StackOverflowGuard.config.json", "Res.StackOverflowGuard.config.json" },
            { "Wasp 3.1.xml", "Res.Wasp31.xml" },
            { "StartGuard.vbs", "Res.StartGuard.vbs" },
            { "install.ps1", "Res.install.ps1" },
            { "uninstall.ps1", "Res.uninstall.ps1" },
            { "uninstall.cmd", "Res.uninstall.cmd" },
            { "README.md", "Res.README.md" }
        };

        [STAThread]
        private static int Main(string[] args)
        {
            try { Application.EnableVisualStyles(); } catch { }
            // CLI text (--help / --self-check / argument errors) is UTF-8 when stdout/stderr is redirected, so PowerShell 7, CI and UTF-8 terminals do not see GBK mojibake. A plain WinExe has no console; setting the encoding only when redirected avoids the no-console IOException.
            try
            {
                if (Console.IsOutputRedirected || Console.IsErrorRedirected)
                {
                    Console.SetOut(new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true });
                    Console.SetError(new StreamWriter(Console.OpenStandardError(), new UTF8Encoding(false)) { AutoFlush = true });
                }
            }
            catch { }
            Options o;
            string perr;
            string rfHint = PrescanResultFile(args);
            bool silentHint = false;
            foreach (string a in args) { if (a == "--silent") silentHint = true; }
            if (!TryParse(args, out o, out perr))
            {
                string msg = "命令行参数错误 / Invalid command-line option: " + perr + "\r\n\r\n" + UsageText();
                Dictionary<string, string> res = new Dictionary<string, string>();
                res["status"] = "error";
                res["version"] = Version;
                res["error"] = perr;
                res["log"] = "";
                if (!string.IsNullOrEmpty(rfHint)) { try { WriteResultFileStatic(rfHint, res); } catch { } }
                try { Console.Error.WriteLine(msg); } catch { }
                if (!silentHint) TryMessageBox(msg, Title, MessageBoxIcon.Error);
                return 1;
            }
            if (o.Help)
            {
                string u = UsageText();
                try { Console.WriteLine(u); } catch { }
                if (!o.Silent) TryMessageBox(u, Title, MessageBoxIcon.Information);
                return 0;
            }
            if (o.SelfCheck) return SelfCheck(o);

            Installer inst = new Installer(o);
            int rc = inst.Run();
            if (!o.Silent)
            {
                string text = inst.BuildDialogText(rc == 0);
                TryMessageBox(text, Title, rc == 0 ? MessageBoxIcon.Information : MessageBoxIcon.Error);
            }
            return rc;
        }

        private static bool TryParse(string[] args, out Options o, out string error)
        {
            o = new Options();
            error = null;
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                if (a == null) continue;
                string t = a.Trim();
                if (t.Length == 0) continue;
                if (t == "/?" || t == "/help" || t == "-h" || t == "-help") { o.Help = true; continue; }
                if (!t.StartsWith("--", StringComparison.Ordinal))
                {
                    error = "unexpected argument '" + t + "'";
                    return false;
                }
                string body = t.Substring(2);
                string name = body;
                string val = null;
                int eq = body.IndexOf('=');
                if (eq >= 0) { name = body.Substring(0, eq); val = body.Substring(eq + 1); }
                string key = name.ToLowerInvariant();
                if (key == "user-data" || key == "install-dir" || key == "startup-dir" || key == "result-file")
                {
                    if (val == null)
                    {
                        if (i + 1 >= args.Length) { error = "missing value for --" + name; return false; }
                        string nxt = args[i + 1];
                        if (nxt.StartsWith("--", StringComparison.Ordinal)) { error = "missing value for --" + name; return false; }
                        val = nxt;
                        i++;
                    }
                    val = val.Trim();
                    if (val.Length >= 2 && val[0] == '"' && val[val.Length - 1] == '"') val = val.Substring(1, val.Length - 2).Trim();
                    if (val.Length == 0) { error = "empty value for --" + name; return false; }
                    if (key == "user-data") o.UserData = val;
                    else if (key == "install-dir") o.InstallDir = val;
                    else if (key == "startup-dir") o.StartupDir = val;
                    else o.ResultFile = val;
                }
                else if (key == "silent" || key == "no-start" || key == "no-autostart" || key == "help" || key == "self-check")
                {
                    if (val != null) { error = "option --" + name + " does not take a value"; return false; }
                    if (key == "silent") o.Silent = true;
                    else if (key == "no-start") o.NoStart = true;
                    else if (key == "no-autostart") o.NoAutostart = true;
                    else if (key == "self-check") o.SelfCheck = true;
                    else o.Help = true;
                }
                else
                {
                    error = "unknown option '--" + name + "'";
                    return false;
                }
            }
            return true;
        }

        private static string PrescanResultFile(string[] args)
        {
            for (int i = 0; i < args.Length; i++)
            {
                string a = args[i];
                if (a == null) continue;
                if (a.StartsWith("--result-file=", StringComparison.OrdinalIgnoreCase))
                {
                    string v = a.Substring("--result-file=".Length).Trim();
                    if (v.Length >= 2 && v[0] == '"' && v[v.Length - 1] == '"') v = v.Substring(1, v.Length - 2).Trim();
                    return v.Length == 0 ? null : v;
                }
                if (string.Equals(a, "--result-file", StringComparison.OrdinalIgnoreCase) && i + 1 < args.Length)
                {
                    string v = (args[i + 1] ?? "").Trim();
                    if (v.Length >= 2 && v[0] == '"' && v[v.Length - 1] == '"') v = v.Substring(1, v.Length - 2).Trim();
                    return v.Length == 0 ? null : v;
                }
            }
            return null;
        }

        private static int SelfCheck(Options o)
        {
            try
            {
                List<EmbeddedFile> files = LoadEmbeddedFiles();
                EmbeddedFile payload = files.First(f => f.Name == "Wasp 3.1.xml");
                EmbeddedFile cfg = files.First(f => f.Name == "StackOverflowGuard.config.json");
                string cfgSha = ExtractConfigPayloadSha(cfg);
                if (!string.IsNullOrEmpty(cfgSha) && !string.Equals(cfgSha, payload.Sha256, StringComparison.OrdinalIgnoreCase))
                {
                    throw new SetupException("embedded payload/config mismatch: config recoveryCraftSha256=" + cfgSha + " but embedded Wasp 3.1.xml=" + payload.Sha256);
                }
                StringBuilder sb = new StringBuilder();
                sb.Append("JunoStackOverflowGuard-Setup v" + Version + " self-check: OK").Append("\r\n");
                sb.Append("embedded files: " + files.Count + "/" + FileNames.Length + " match the embedded manifest").Append("\r\n");
                foreach (EmbeddedFile f in files)
                {
                    sb.Append("  ").Append(f.Name).Append(" | ").Append(f.Size).Append(" | ").Append(f.Sha256).Append("\r\n");
                }
                if (!string.IsNullOrEmpty(o.ResultFile))
                {
                    Dictionary<string, string> res = new Dictionary<string, string>();
                    res["status"] = "ok";
                    res["version"] = Version;
                    res["selfCheck"] = "ok";
                    res["embeddedFiles"] = files.Count.ToString();
                    res["payloadSha256"] = payload.Sha256;
                    res["error"] = "";
                    res["log"] = "";
                    WriteResultFileStatic(o.ResultFile, res);
                }
                try { Console.WriteLine(sb.ToString()); } catch { }
                if (!o.Silent) TryMessageBox(sb.ToString(), Title, MessageBoxIcon.Information);
                return 0;
            }
            catch (Exception ex)
            {
                string msg = "self-check FAILED: " + ex.Message;
                if (!string.IsNullOrEmpty(o.ResultFile))
                {
                    Dictionary<string, string> res = new Dictionary<string, string>();
                    res["status"] = "error";
                    res["version"] = Version;
                    res["selfCheck"] = "error";
                    res["error"] = ex.Message;
                    res["log"] = "";
                    try { WriteResultFileStatic(o.ResultFile, res); } catch { }
                }
                try { Console.Error.WriteLine(msg); } catch { }
                if (!o.Silent) TryMessageBox(msg, Title, MessageBoxIcon.Error);
                return 1;
            }
        }

        internal static List<EmbeddedFile> LoadEmbeddedFiles()
        {
            Assembly asm = Assembly.GetExecutingAssembly();
            string manifestText;
            using (Stream ms = asm.GetManifestResourceStream("Res.Manifest"))
            {
                if (ms == null) throw new SetupException("embedded manifest missing from the installer exe; the exe may be corrupted -- re-copy it");
                using (StreamReader sr = new StreamReader(ms, new UTF8Encoding(false)))
                {
                    manifestText = sr.ReadToEnd();
                }
            }
            Dictionary<string, string[]> manifest = new Dictionary<string, string[]>(StringComparer.OrdinalIgnoreCase);
            foreach (string raw in manifestText.Split(new char[] { '\n', '\r' }, StringSplitOptions.RemoveEmptyEntries))
            {
                string line = raw.Trim();
                if (line.Length == 0 || line.StartsWith("#")) continue;
                string[] parts = line.Split('|');
                if (parts.Length < 3) throw new SetupException("embedded manifest is malformed: " + line);
                manifest[parts[0].Trim()] = new string[] { parts[1].Trim().ToLowerInvariant(), parts[2].Trim() };
            }
            List<EmbeddedFile> list = new List<EmbeddedFile>();
            foreach (string name in FileNames)
            {
                if (!manifest.ContainsKey(name)) throw new SetupException("embedded manifest is missing an entry for '" + name + "'; the installer exe may be corrupted -- re-copy it");
                string expectedSha = manifest[name][0];
                long expectedSize;
                if (!long.TryParse(manifest[name][1], out expectedSize)) throw new SetupException("embedded manifest has a bad size for '" + name + "'");
                string resName = ResourceMap[name];
                byte[] bytes;
                using (Stream rs = asm.GetManifestResourceStream(resName))
                {
                    if (rs == null) throw new SetupException("embedded resource missing for '" + name + "' (" + resName + "); the installer exe may be corrupted -- re-copy it");
                    using (MemoryStream mem = new MemoryStream())
                    {
                        rs.CopyTo(mem);
                        bytes = mem.ToArray();
                    }
                }
                string actualSha = Util.Sha256Hex(bytes);
                if (bytes.Length != expectedSize || !string.Equals(actualSha, expectedSha, StringComparison.OrdinalIgnoreCase))
                {
                    throw new SetupException("embedded file '" + name + "' failed self-check: expected " + expectedSize + " bytes/" + expectedSha + ", got " + bytes.Length + " bytes/" + actualSha + "; the installer exe may be corrupted -- re-copy it");
                }
                list.Add(new EmbeddedFile { Resource = resName, Name = name, Sha256 = expectedSha, Size = expectedSize, Bytes = bytes });
            }
            return list;
        }

        internal static string ExtractConfigPayloadSha(EmbeddedFile cfg)
        {
            string text = Encoding.UTF8.GetString(cfg.Bytes);
            Match m = Regex.Match(text, "\"recoveryCraftSha256\"\\s*:\\s*\"([0-9a-fA-F]{64})\"");
            return m.Success ? m.Groups[1].Value.ToLowerInvariant() : null;
        }

        internal static void TryMessageBox(string text, string title, MessageBoxIcon icon)
        {
            try { MessageBox.Show(text, title, MessageBoxButtons.OK, icon); } catch { }
        }

        internal static string UsageText()
        {
            StringBuilder sb = new StringBuilder();
            sb.Append("Juno StackOverflowGuard — 一键安装器 / One-click setup  v" + Version).Append("\r\n");
            sb.Append("\r\n");
            sb.Append("用法 / Usage:").Append("\r\n");
            sb.Append("  JunoStackOverflowGuard-Setup.exe [options]").Append("\r\n");
            sb.Append("  不带参数 = 一键安装/升级/修复：自动定位朱诺用户数据目录，安装守护并启动。").Append("\r\n");
            sb.Append("  no arguments = one-click install/upgrade/repair: locate the Juno user data folder, install and start the guard.").Append("\r\n");
            sb.Append("\r\n");
            sb.Append("选项 / Options:").Append("\r\n");
            sb.Append("  --user-data=<dir>     朱诺用户数据目录 / Juno user data folder").Append("\r\n");
            sb.Append("                        default: %USERPROFILE%\\AppData\\LocalLow\\Jundroo\\SimpleRockets 2").Append("\r\n");
            sb.Append("  --install-dir=<dir>   守护安装目录 / guard install folder (default: <user-data>\\StackOverflowGuard)").Append("\r\n");
            sb.Append("  --startup-dir=<dir>   开机自启文件夹 / Startup folder (default: current user's Startup folder)").Append("\r\n");
            sb.Append("  --silent              不显示弹窗，只用退出码/日志/--result-file 汇报 / no dialogs").Append("\r\n");
            sb.Append("  --no-start            不停止也不启动守护，只写文件/自启 / do not stop or start the guard").Append("\r\n");
            sb.Append("  --no-autostart        不写开机自启（不删除已有自启项）/ do not write the Startup entry (existing entry left as is)").Append("\r\n");
            sb.Append("  --result-file=<file>  把结果写成 key=value 文本 / write a key=value result file").Append("\r\n");
            sb.Append("  --self-check          只校验 exe 内嵌的 8 个文件（不安装、不写盘）/ verify embedded files only, no install").Append("\r\n");
            sb.Append("  --help                显示本帮助 / show this help").Append("\r\n");
            sb.Append("  (--option value 等价于 --option=value / --option value works too)").Append("\r\n");
            sb.Append("\r\n");
            sb.Append("退出码 / Exit codes: 0 = 成功 / success, 1 = 失败 / failure").Append("\r\n");
            sb.Append("\r\n");
            sb.Append("默认动作 / Default behaviour:").Append("\r\n");
            sb.Append("  1. 校验内嵌 8 文件 sha256 / verify the 8 embedded files").Append("\r\n");
            sb.Append("  2. 停止本安装目录里正在运行的旧守护（只停本目录的）/ stop the old guard running from THIS folder only").Append("\r\n");
            sb.Append("  3. 原子写入 8 个文件；保留 backups/、state.json、guard.log / write the 8 files; keep backups/, state.json, guard.log").Append("\r\n");
            sb.Append("  4. 写 Startup\\JunoStackOverflowGuard.vbs / write the autostart entry").Append("\r\n");
            sb.Append("  5. 启动隐藏守护并用 -Status 校验 RUNNING + payload OK / start the hidden guard and verify -Status").Append("\r\n");
            sb.Append("  不碰 editor craft、ISD、GameState.xml、Settings.xml；不杀游戏进程。").Append("\r\n");
            sb.Append("  Never touches the editor craft, ISD craft, GameState.xml or Settings.xml; never kills the game.").Append("\r\n");
            sb.Append("\r\n");
            sb.Append("日志 / Log: <install-dir>\\installer.log (appended; early path errors go to %TEMP%\\JunoStackOverflowGuard-Setup.log)").Append("\r\n");
            return sb.ToString();
        }

        internal static void WriteResultFileStatic(string path, Dictionary<string, string> pairs)
        {
            string full = Path.GetFullPath(path.Trim());
            string dir = Path.GetDirectoryName(full);
            if (!string.IsNullOrEmpty(dir) && !Directory.Exists(dir)) Directory.CreateDirectory(dir);
            StringBuilder sb = new StringBuilder();
            foreach (KeyValuePair<string, string> kv in pairs)
            {
                string v = (kv.Value ?? "").Replace("\r", " ").Replace("\n", " ");
                sb.Append(kv.Key).Append('=').Append(v).Append("\r\n");
            }
            Util.AtomicWrite(full, new UTF8Encoding(false).GetBytes(sb.ToString()));
        }
    }

    internal sealed class Installer
    {
        private readonly Options opt;
        private readonly object logLock = new object();
        private string logPath = null;
        private string userData = null;
        private string installDir = null;
        private string startupDir = null;
        private string startupVbsPath = null;
        private string action = null;
        private string errorText = null;
        private string resultWriteError = null;
        private int? guardPid = null;
        private List<int> stoppedPids = new List<int>();
        private bool autostartWritten = false;
        private bool mutexHeld = false;
        private Mutex mutex = null;

        public Installer(Options options)
        {
            opt = options;
        }

        public int Run()
        {
            int rc;
            try
            {
                rc = RunCore();
            }
            catch (SetupException ex)
            {
                errorText = ex.Message;
                Log("ERROR", ex.Message);
                rc = 1;
            }
            catch (Exception ex)
            {
                errorText = "unexpected error: " + ex.GetType().Name + ": " + ex.Message;
                Log("ERROR", errorText);
                rc = 1;
            }
            if (!string.IsNullOrEmpty(opt.ResultFile))
            {
                try
                {
                    WriteResultFile();
                }
                catch (Exception ex)
                {
                    resultWriteError = ex.Message;
                    Log("ERROR", "failed to write --result-file '" + opt.ResultFile + "': " + ex.Message);
                    if (rc == 0)
                    {
                        rc = 1;
                        errorText = "guard was installed, but the --result-file could not be written: " + ex.Message;
                    }
                }
            }
            ReleaseMutex();
            return rc;
        }

        private int RunCore()
        {
            // ---- 1. resolve paths (never create <user-data> itself) ----
            string defaultUserData = Util.GetDefaultUserData();
            bool userDataExplicit = !string.IsNullOrWhiteSpace(opt.UserData);
            bool installDirExplicit = !string.IsNullOrWhiteSpace(opt.InstallDir);

            if (userDataExplicit)
            {
                try { userData = Util.NormalizePath(opt.UserData); }
                catch (Exception ex) { errorText = "invalid --user-data path '" + opt.UserData + "': " + ex.Message; return FailEarly(); }
                if (!Directory.Exists(userData))
                {
                    errorText = "user data folder not found: " + userData + " (start Juno once, or pass --user-data=<dir>)";
                    return FailEarly();
                }
            }
            else
            {
                userData = defaultUserData;
            }

            if (installDirExplicit)
            {
                try { installDir = Util.NormalizePath(opt.InstallDir); }
                catch (Exception ex) { errorText = "invalid --install-dir path '" + opt.InstallDir + "': " + ex.Message; return FailEarly(); }
            }
            else
            {
                if (!Directory.Exists(userData))
                {
                    errorText = "user data folder not found: " + userData + " (start Juno once, or pass --user-data=<dir>)";
                    return FailEarly();
                }
                installDir = Util.NormalizePath(Path.Combine(userData, "StackOverflowGuard"));
            }
            if (File.Exists(installDir))
            {
                errorText = "install path is a file, not a folder: " + installDir;
                return FailEarly();
            }

            if (!string.IsNullOrWhiteSpace(opt.StartupDir))
            {
                try { startupDir = Util.NormalizePath(opt.StartupDir); }
                catch (Exception ex) { errorText = "invalid --startup-dir path '" + opt.StartupDir + "': " + ex.Message; return FailEarly(); }
            }
            else
            {
                startupDir = Util.GetDefaultStartupDir();
            }
            startupVbsPath = Path.Combine(startupDir, "JunoStackOverflowGuard.vbs");

            // ---- 2. log + install folder ----
            try
            {
                if (!Directory.Exists(installDir)) Directory.CreateDirectory(installDir);
                logPath = Path.Combine(installDir, "installer.log");
            }
            catch (Exception ex)
            {
                errorText = "cannot create install folder '" + installDir + "': " + ex.Message;
                return FailEarly();
            }

            Log("INFO", "=== Juno StackOverflowGuard one-click setup v" + Program.Version + " ===");
            Log("INFO", "args: " + Util.JoinArgs(opt));
            Log("INFO", "userData=" + userData + (Directory.Exists(userData) ? "" : " (not found)"));
            Log("INFO", "installDir=" + installDir);
            Log("INFO", "startupDir=" + startupDir + " startupVbs=" + startupVbsPath);
            Log("INFO", "flags: silent=" + opt.Silent + " noStart=" + opt.NoStart + " noAutostart=" + opt.NoAutostart);

            // ---- 3. validate embedded files BEFORE touching anything ----
            List<EmbeddedFile> files = Program.LoadEmbeddedFiles();
            EmbeddedFile payload = files.First(f => f.Name == "Wasp 3.1.xml");
            EmbeddedFile cfgFile = files.First(f => f.Name == "StackOverflowGuard.config.json");
            string cfgSha = Program.ExtractConfigPayloadSha(cfgFile);
            if (!string.IsNullOrEmpty(cfgSha) && !string.Equals(cfgSha, payload.Sha256, StringComparison.OrdinalIgnoreCase))
            {
                throw new SetupException("embedded payload/config mismatch: config recoveryCraftSha256=" + cfgSha + " but embedded Wasp 3.1.xml=" + payload.Sha256 + "; the installer exe may be corrupted -- re-copy it");
            }
            Log("INFO", "embedded files verified: " + files.Count + "/" + Program.FileNames.Length + " (payload sha256=" + payload.Sha256 + ")");

            // ---- 4. per-install-folder mutex (serialises double-click / concurrent runs) ----
            string mutexName = "Local\\JunoStackOverflowGuardSetup_" + Util.Sha256Hex(Encoding.UTF8.GetBytes(installDir.ToLowerInvariant())).Substring(0, 16);
            mutex = new Mutex(false, mutexName);
            try { mutexHeld = mutex.WaitOne(60000); }
            catch (AbandonedMutexException) { mutexHeld = true; }
            if (!mutexHeld) throw new SetupException("another setup instance is already running for this folder (waited 60s): " + installDir);
            Log("INFO", "setup mutex acquired: " + mutexName);

            // ---- 5. record what we found (read-only) ----
            string ps1Dest = Path.Combine(installDir, "StackOverflowGuard.ps1");
            bool existed = File.Exists(ps1Dest);
            action = existed ? "upgraded" : "installed";
            Log("INFO", "action=" + action + " existing: guardFiles=" + (existed ? "yes" : "no") + " backups=" + CountBackups(installDir) + " state.json=" + (File.Exists(Path.Combine(installDir, "state.json")) ? "yes" : "no") + " guard.log=" + (File.Exists(Path.Combine(installDir, "guard.log")) ? "yes" : "no"));

            // ---- 6. stop the old guard running from THIS install folder only ----
            if (!opt.NoStart)
            {
                List<ProcInfo> old = QueryGuardProcesses(installDir);
                stoppedPids = old.Select(p => p.Pid).ToList();
                if (old.Count > 0)
                {
                    Log("INFO", "stopping old guard process(es) from this folder: pid " + PidsText(stoppedPids));
                    foreach (ProcInfo p in old)
                    {
                        try { using (Process pr = Process.GetProcessById(p.Pid)) { pr.Kill(); } }
                        catch (Exception ex) { Log("WARN", "could not kill pid " + p.Pid + ": " + ex.Message); }
                    }
                    Stopwatch sw = Stopwatch.StartNew();
                    List<ProcInfo> left = new List<ProcInfo>();
                    while (true)
                    {
                        left = QueryGuardProcesses(installDir);
                        if (left.Count == 0) break;
                        if (sw.ElapsedMilliseconds > 8000) break;
                        Thread.Sleep(200);
                    }
                    if (left.Count > 0)
                    {
                        throw new SetupException("could not stop the old guard process(es) in " + installDir + " (pid " + PidsText(left.Select(p => p.Pid).ToList()) + "); close them or run uninstall.cmd, then retry");
                    }
                    Log("INFO", "old guard stopped: pid " + PidsText(stoppedPids));
                }
                else
                {
                    Log("INFO", "no old guard running for this folder");
                }
            }
            else
            {
                Log("INFO", "guard stop/start skipped (--no-start)");
            }

            // ---- 7. write the 8 files atomically, verifying each read-back ----
            foreach (EmbeddedFile f in files)
            {
                string dest = Path.Combine(installDir, f.Name);
                try { Util.AtomicWrite(dest, f.Bytes); }
                catch (Exception ex)
                {
                    throw new SetupException("failed to write '" + f.Name + "' into " + installDir + ": " + ex.Message + " (files may be partially updated; fix the cause and run the installer again)");
                }
                string back;
                try { back = Util.Sha256HexFile(dest); }
                catch (Exception ex) { throw new SetupException("failed to read back '" + f.Name + "': " + ex.Message); }
                if (!string.Equals(back, f.Sha256, StringComparison.OrdinalIgnoreCase))
                {
                    throw new SetupException("verify failed after writing '" + f.Name + "': expected sha256=" + f.Sha256 + " got " + back);
                }
                Log("INFO", "wrote " + f.Name + " (" + f.Size + " bytes, sha256=" + f.Sha256 + ")");
            }

            // ---- 8. autostart entry (byte-identical to install.ps1 output) ----
            if (!opt.NoAutostart)
            {
                if (File.Exists(startupDir)) throw new SetupException("startup path is a file, not a folder: " + startupDir);
                try { if (!Directory.Exists(startupDir)) Directory.CreateDirectory(startupDir); }
                catch (Exception ex) { throw new SetupException("cannot create startup folder '" + startupDir + "': " + ex.Message); }
                byte[] vbsBytes = Util.BuildStartupVbsBytes(installDir);
                string vsha = Util.Sha256Hex(vbsBytes);
                try { Util.AtomicWrite(startupVbsPath, vbsBytes); }
                catch (Exception ex) { throw new SetupException("failed to write autostart entry '" + startupVbsPath + "': " + ex.Message); }
                string vback;
                try { vback = Util.Sha256HexFile(startupVbsPath); }
                catch (Exception ex) { throw new SetupException("failed to read back autostart entry '" + startupVbsPath + "': " + ex.Message); }
                if (!string.Equals(vback, vsha, StringComparison.OrdinalIgnoreCase))
                {
                    throw new SetupException("verify failed after writing autostart entry '" + startupVbsPath + "': expected sha256=" + vsha + " got " + vback);
                }
                autostartWritten = true;
                Log("INFO", "wrote autostart entry " + startupVbsPath + " (" + vbsBytes.Length + " bytes, sha256=" + vsha + ")");
            }
            else
            {
                Log("INFO", "autostart skipped (--no-autostart; any existing autostart entry was left untouched)");
            }

            // ---- 9. start the hidden guard and verify with -Status ----
            if (!opt.NoStart)
            {
                string startGuard = Path.Combine(installDir, "StartGuard.vbs");
                if (!File.Exists(startGuard)) throw new SetupException("StartGuard.vbs is missing after install: " + startGuard);
                try
                {
                    ProcessStartInfo psi = new ProcessStartInfo("wscript.exe", "\"" + startGuard + "\"");
                    psi.UseShellExecute = false;
                    psi.CreateNoWindow = true;
                    // wscript.exe (WSH) writes its script cache under the current directory when %SystemDrive% is missing from the environment; use TEMP so no stray files can ever land in the install directory.
                    psi.WorkingDirectory = Path.GetTempPath();
                    using (Process p = Process.Start(psi)) { }
                }
                catch (Exception ex)
                {
                    throw new SetupException("could not launch '" + startGuard + "': " + ex.Message);
                }
                Log("INFO", "guard launch requested: wscript.exe " + startGuard);

                Stopwatch sw = Stopwatch.StartNew();
                StatusResult last = null;
                List<ProcInfo> running = new List<ProcInfo>();
                while (sw.ElapsedMilliseconds < 15000)
                {
                    Thread.Sleep(350);
                    running = QueryGuardProcesses(installDir);
                    if (running.Count > 0)
                    {
                        last = RunStatus(installDir);
                        if (last.Ok) break;
                    }
                }
                if (running.Count == 0)
                {
                    throw new SetupException("guard process did not appear within 15s of launching StartGuard.vbs; see '" + Path.Combine(installDir, "guard.log") + "' or run StartGuard.vbs manually");
                }
                if (last == null || !last.Ok)
                {
                    string d = (last == null) ? "(no -Status output)" : last.Detail;
                    throw new SetupException("guard process appeared (pid " + running[0].Pid + ") but the read-only -Status check did not report RUNNING + payload OK within 15s: " + d + "; see '" + Path.Combine(installDir, "guard.log") + "'");
                }
                guardPid = running[0].Pid;
                Log("INFO", "guard running: pid=" + guardPid + "; -Status verified: RUNNING + payload OK");
            }
            else
            {
                Log("INFO", "guard start skipped (--no-start)");
            }

            Log("INFO", "installer finished: OK (action=" + action + (guardPid.HasValue ? ", guardPid=" + guardPid.Value : "") + ")");
            return 0;
        }

        private int FailEarly()
        {
            if (string.IsNullOrEmpty(logPath))
            {
                try { logPath = Path.Combine(Path.GetTempPath(), "JunoStackOverflowGuard-Setup.log"); } catch { }
            }
            Log("ERROR", errorText);
            return 1;
        }

        private void Log(string level, string msg)
        {
            string line = "[" + DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "] [" + level + "] " + Util.OneLine(msg);
            lock (logLock)
            {
                if (string.IsNullOrEmpty(logPath)) logPath = Path.Combine(Path.GetTempPath(), "JunoStackOverflowGuard-Setup.log");
                bool written = false;
                for (int attempt = 0; attempt < 4 && !written; attempt++)
                {
                    try
                    {
                        File.AppendAllText(logPath, line + "\r\n", new UTF8Encoding(false));
                        written = true;
                    }
                    catch
                    {
                        if (attempt < 3)
                        {
                            try { System.Threading.Thread.Sleep(25); } catch { }
                        }
                    }
                }
                if (!written)
                {
                    try
                    {
                        string fallback = Path.Combine(Path.GetTempPath(), "JunoStackOverflowGuard-Setup.log");
                        if (!string.Equals(logPath, fallback, StringComparison.OrdinalIgnoreCase))
                        {
                            // Never permanently switch logPath here: a transient sharing violation (e.g. two setups at once) must not move later lines and the result file's "log" key to %TEMP%.
                            File.AppendAllText(fallback, line + "\r\n", new UTF8Encoding(false));
                        }
                    }
                    catch { }
                }
            }
        }

        private void ReleaseMutex()
        {
            try
            {
                if (mutex != null)
                {
                    if (mutexHeld) { try { mutex.ReleaseMutex(); } catch { } }
                    try { mutex.Dispose(); } catch { }
                    mutex = null;
                    mutexHeld = false;
                }
            }
            catch { }
        }

        private void WriteResultFile()
        {
            List<KeyValuePair<string, string>> pairs = new List<KeyValuePair<string, string>>();
            pairs.Add(new KeyValuePair<string, string>("status", errorText == null ? "ok" : "error"));
            pairs.Add(new KeyValuePair<string, string>("version", Program.Version));
            pairs.Add(new KeyValuePair<string, string>("action", action ?? ""));
            pairs.Add(new KeyValuePair<string, string>("installDir", installDir ?? ""));
            pairs.Add(new KeyValuePair<string, string>("userData", userData ?? ""));
            pairs.Add(new KeyValuePair<string, string>("startupDir", startupDir ?? ""));
            pairs.Add(new KeyValuePair<string, string>("startupVbs", autostartWritten ? (startupVbsPath ?? "") : ""));
            pairs.Add(new KeyValuePair<string, string>("guardPid", guardPid.HasValue ? guardPid.Value.ToString() : ""));
            pairs.Add(new KeyValuePair<string, string>("oldGuardPids", string.Join(",", stoppedPids.Select(x => x.ToString()).ToArray())));
            pairs.Add(new KeyValuePair<string, string>("log", logPath ?? ""));
            pairs.Add(new KeyValuePair<string, string>("error", errorText ?? ""));
            Dictionary<string, string> d = new Dictionary<string, string>();
            foreach (KeyValuePair<string, string> kv in pairs) d[kv.Key] = kv.Value;
            Program.WriteResultFileStatic(opt.ResultFile, d);
        }

        public string BuildDialogText(bool success)
        {
            string nl = "\r\n";
            StringBuilder sb = new StringBuilder();
            string log = string.IsNullOrEmpty(logPath) ? "(none)" : logPath;
            if (success)
            {
                sb.Append("✅ 安装完成 / Installation complete").Append(nl).Append(nl);
                sb.Append("守护已安装并在后台运行 / The guard is installed and running in the background.").Append(nl);
                if (guardPid.HasValue) sb.Append("  守护进程 / Guard process: pid ").Append(guardPid.Value).Append(nl);
                else if (opt.NoStart) sb.Append("  守护未启动 / Guard not started (--no-start)").Append(nl);
                sb.Append("  安装目录 / Install folder: ").Append(installDir).Append(nl);
                if (autostartWritten) sb.Append("  开机自启 / Autostart: ").Append(startupVbsPath).Append(nl);
                else sb.Append("  开机自启 / Autostart: skipped (--no-autostart)").Append(nl);
                sb.Append(nl);
                sb.Append("原有备份和已处理记录均保留（backups/、state.json、guard.log）。").Append(nl);
                sb.Append("Existing backups and handled-state were preserved (backups/, state.json, guard.log).").Append(nl);
                sb.Append(nl);
                sb.Append("接下来 / Next:").Append(nl);
                sb.Append("  · 正常使用游戏即可；栈溢出闪退且游戏退出后，守护会自动把设计器载具换回 Wasp 3.1。").Append(nl);
                sb.Append("    Just use the game; after a stack-overflow crash and game exit, the guard restores the designer craft to Wasp 3.1.").Append(nl);
                sb.Append("  · 说明（中英双语）/ Docs (bilingual): ").Append(Path.Combine(installDir, "README.md")).Append(nl);
                sb.Append("  · 卸载 / Uninstall: 双击 / double-click ").Append(Path.Combine(installDir, "uninstall.cmd")).Append(nl);
                sb.Append("  · 安装日志 / Setup log: ").Append(log).Append(nl);
                sb.Append(nl);
                sb.Append("本次操作 / This run: action=").Append(action ?? "?").Append(", files=").Append(Program.FileNames.Length).Append(", embedded self-check=OK");
                if (stoppedPids.Count > 0) sb.Append(", stopped old guard pid=").Append(PidsText(stoppedPids));
            }
            else
            {
                sb.Append("❌ 安装失败 / Installation failed").Append(nl).Append(nl);
                sb.Append(errorText ?? "unknown error").Append(nl).Append(nl);
                sb.Append("安装日志 / Setup log: ").Append(log).Append(nl);
                if (!string.IsNullOrEmpty(installDir)) sb.Append("安装目录 / Install folder: ").Append(installDir).Append(nl);
                sb.Append(nl);
                sb.Append("提示 / Hints:").Append(nl);
                sb.Append("  · 修正上面的问题后，重新双击安装器即可重试；backups/ 不会丢。").Append(nl);
                sb.Append("    Fix the problem and run the installer again; backups/ are preserved.").Append(nl);
                sb.Append("  · 若文件只更新了一部分，重试会覆盖修正；也可先运行 uninstall.cmd 再安装。").Append(nl);
                sb.Append("    If files were only partially updated, retry overwrites them; or run uninstall.cmd first.").Append(nl);
                sb.Append("  · 参数用法 / Options: 运行安装器加 --help 查看 / run the installer with --help.").Append(nl);
                if (!string.IsNullOrEmpty(resultWriteError)) sb.Append(nl).Append("注意 / Note: ").Append(resultWriteError).Append(nl);
            }
            return sb.ToString();
        }

        private static string PidsText(List<int> pids)
        {
            return string.Join(",", pids.Select(x => x.ToString()).ToArray());
        }

        private static int CountBackups(string dir)
        {
            try
            {
                string b = Path.Combine(dir, "backups");
                if (!Directory.Exists(b)) return 0;
                return Directory.GetFiles(b, "editor-crashed-*.xml").Length;
            }
            catch { return 0; }
        }

        // Only powershell.exe processes whose command line contains the FULL path of
        // <installDir>\StackOverflowGuard.ps1 (so a guard in another folder, e.g. a sandbox
        // or a "StackOverflowGuard2" sibling, is never touched). -Status probes are excluded.
        private static List<ProcInfo> QueryGuardProcesses(string installDir)
        {
            List<ProcInfo> list = new List<ProcInfo>();
            string ps1 = Path.Combine(installDir, "StackOverflowGuard.ps1");
            using (ManagementObjectSearcher searcher = new ManagementObjectSearcher("SELECT ProcessId, CommandLine FROM Win32_Process WHERE Name = 'powershell.exe'"))
            using (ManagementObjectCollection results = searcher.Get())
            {
                foreach (ManagementObject mo in results)
                {
                    try
                    {
                        int pid = Convert.ToInt32(mo["ProcessId"]);
                        if (pid == Process.GetCurrentProcess().Id) continue;
                        string cmd = (mo["CommandLine"] == null) ? "" : mo["CommandLine"].ToString();
                        if (cmd.IndexOf(ps1, StringComparison.OrdinalIgnoreCase) < 0) continue;
                        if (Regex.IsMatch(cmd, @"(^|\s)-Status(\s|$)", RegexOptions.IgnoreCase)) continue;
                        list.Add(new ProcInfo { Pid = pid, CommandLine = cmd });
                    }
                    catch { }
                }
            }
            return list;
        }

        private static StatusResult RunStatus(string installDir)
        {
            StatusResult r = new StatusResult();
            string ps1 = Path.Combine(installDir, "StackOverflowGuard.ps1");
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo("powershell.exe", "-NoProfile -ExecutionPolicy Bypass -File \"" + ps1 + "\" -Status");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.RedirectStandardOutput = true;
                psi.RedirectStandardError = true;
                psi.WorkingDirectory = installDir;
                StringBuilder so = new StringBuilder();
                StringBuilder se = new StringBuilder();
                using (Process p = new Process())
                {
                    p.StartInfo = psi;
                    p.OutputDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) so.AppendLine(e.Data); };
                    p.ErrorDataReceived += delegate(object s, DataReceivedEventArgs e) { if (e.Data != null) se.AppendLine(e.Data); };
                    p.Start();
                    p.BeginOutputReadLine();
                    p.BeginErrorReadLine();
                    if (!p.WaitForExit(12000))
                    {
                        try { p.Kill(); } catch { }
                        r.Ok = false;
                        r.Output = so.ToString();
                        r.Detail = "-Status command timed out after 12s";
                        return r;
                    }
                    try { p.WaitForExit(); } catch { }
                }
                string outText = so.ToString();
                string errText = se.ToString();
                r.Output = outText + (errText.Length > 0 ? "\n[stderr] " + errText : "");
                bool running = Regex.IsMatch(outText, @"(?m)^guard\s*:\s*RUNNING\b");
                bool payloadOk = Regex.IsMatch(outText, @"(?m)^payload\s*:\s*OK\b");
                r.Ok = running && payloadOk;
                r.Detail = "running=" + running + " payloadOK=" + payloadOk + "; output=" + Util.OneLine(outText + " " + errText);
                return r;
            }
            catch (Exception ex)
            {
                r.Ok = false;
                r.Detail = "-Status failed to run: " + ex.Message;
                return r;
            }
        }
    }
}
