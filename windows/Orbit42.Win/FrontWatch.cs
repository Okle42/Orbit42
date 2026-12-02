using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using Orbit42.Hooks;

namespace Orbit42;

/// 搶前景紀錄（Mac Sources/Orbit42/FrontWatch.swift，98e2bf2；Windows T1202175425）：前景視窗換了就寫進 front.log（orbit\Core\FrontLog.cs）。
/// 只聽系統事件 SetWinEventHook(EVENT_SYSTEM_FOREGROUND)（WINEVENT_OUTOFCONTEXT ⇒ 回呼在裝 hook 的 UI 執行緒，要有訊息迴圈），不輪詢。
/// 換到 Orbit42 自己 ⇒ kind inside、掛 2 秒內記的原因（FrontLog.Note）；換到別的程式 ⇒ 往上找父程序，落在某個 AI session 底下就記那個組員
sealed class FrontWatch
{
    public static readonly FrontWatch Shared = new();
    IntPtr hook;
    WinEventProc? proc;                  // 留住委派，不然 GC 收掉 hook 會當
    (string? name, string? exe, int pid)? prev;
    (IntPtr hwnd, DateTime at)? lastInside;

    public void Start()
    {
        if (hook != IntPtr.Zero) return;
        proc = OnEvent;
        hook = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, IntPtr.Zero, proc, 0, 0, WINEVENT_OUTOFCONTEXT);
        OrbitApp.Log(hook != IntPtr.Zero ? "front watch on" : $"front watch failed {Marshal.GetLastWin32Error()}");
    }

    public void Stop() { if (hook != IntPtr.Zero) { UnhookWinEvent(hook); hook = IntPtr.Zero; } }

    void OnEvent(IntPtr h, uint ev, IntPtr hwnd, int idObject, int idChild, uint thread, uint time)
    {
        try { Foreground(hwnd, DateTime.UtcNow); } catch (Exception x) { OrbitApp.Log($"front watch {x.Message}"); }
    }

    void Foreground(IntPtr hwnd, DateTime now)
    {
        if (hwnd == IntPtr.Zero) return;
        GetWindowThreadProcessId(hwnd, out var upid);
        int pid = (int)upid, me = Environment.ProcessId;
        var title = Title(hwnd);
        if (pid == me)
        {
            // 同一個視窗 1 秒內重複的不記（Mac becameKey 同規則）
            if (lastInside is { } l && l.hwnd == hwnd && (now - l.at).TotalSeconds < 1) return;
            lastInside = (hwnd, now);
            var i = FrontLog.Intent(now);
            var p0 = prev; prev = ("Orbit42", "Orbit42.exe", me);
            FrontLog.Append(new FrontEvent(now, "inside", "視窗" + (title.Length > 0 ? $"「{title}」" : $" 0x{hwnd.ToInt64():X}"), "Orbit42.exe", me,
                                           p0?.name, p0?.exe, p0?.pid, i?.Source, i?.Who));
            return;
        }
        var tree = ProcSnap.Take();
        var exe = tree.TryGetValue(pid, out var e) ? e.exe : null;
        var name = AppName(pid, exe, title);
        var chain = ProcSnap.Ancestors(tree, pid);
        var who = Session(chain.Select(c => c.pid).Prepend(pid).ToList());
        var p = prev; prev = (name, exe, pid);
        FrontLog.Append(new FrontEvent(now, "app", name, exe, pid, p?.name, p?.exe, p?.pid, null, who,
                                       chain.Count > 0 ? chain.Select(c => c.exe).ToList() : null));
    }

    /// 給人看的名字：檔案描述（例如「Google Chrome」）→ 視窗標題 → exe
    static string AppName(int pid, string? exe, string title)
    {
        try { using var pr = Process.GetProcessById(pid); var d = pr.MainModule?.FileVersionInfo.FileDescription; if (!string.IsNullOrWhiteSpace(d)) return d!.Trim(); } catch { }
        return title.Length > 0 ? Board.Prefix(title, 60) : exe ?? $"pid {pid}";
    }

    static string Title(IntPtr hwnd)
    {
        var sb = new StringBuilder(256);
        return GetWindowTextW(hwnd, sb, sb.Capacity) > 0 ? sb.ToString() : "";
    }

    /// 父程序裡有某個 AI session（~/.claude/sessions 記的 pid）⇒ 那個組員的名字
    static string? Session(List<int> pids)
    {
        if (pids.Count == 0) return null;
        var set = pids.ToHashSet();
        var r = PeerSession.Live().FirstOrDefault(s => set.Contains(s.Pid));
        if (r == null) return null;
        return NicknameStore.Get(r.SessionId)?.Name ?? r.Name ?? $"session pid {r.Pid}";
    }

    delegate void WinEventProc(IntPtr hWinEventHook, uint ev, IntPtr hwnd, int idObject, int idChild, uint thread, uint time);
    const uint EVENT_SYSTEM_FOREGROUND = 3, WINEVENT_OUTOFCONTEXT = 0;
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr SetWinEventHook(uint min, uint max, IntPtr mod, WinEventProc proc, uint pid, uint thread, uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr h);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextW(IntPtr hwnd, StringBuilder s, int n);
}

/// 程序快照（pid → 父 pid、exe 名稱）
static class ProcSnap
{
    public static Dictionary<int, (int ppid, string exe)> Take()
    {
        var d = new Dictionary<int, (int, string)>();
        var h = CreateToolhelp32Snapshot(2 /*TH32CS_SNAPPROCESS*/, 0);
        if (h == IntPtr.Zero || h == new IntPtr(-1)) return d;
        try
        {
            var e = new PROCESSENTRY32 { dwSize = (uint)Marshal.SizeOf<PROCESSENTRY32>() };
            for (bool ok = Process32FirstW(h, ref e); ok; ok = Process32NextW(h, ref e)) d[(int)e.th32ProcessID] = ((int)e.th32ParentProcessID, e.szExeFile);
        }
        finally { CloseHandle(h); }
        return d;
    }

    /// 往上最多 12 層（不含 System／pid 0、4）；父 pid 被重用（父比子晚開）這裡不分辨，只拿來找「誰開的」參考
    public static List<(int pid, string exe)> Ancestors(Dictionary<int, (int ppid, string exe)> t, int pid)
    {
        var outp = new List<(int, string)>();
        var seen = new HashSet<int> { pid };
        for (var p = t.TryGetValue(pid, out var e) ? e.ppid : 0; p > 4 && outp.Count < 12 && seen.Add(p) && t.TryGetValue(p, out var q); p = q.ppid)
            outp.Add((p, q.exe));
        return outp;
    }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct PROCESSENTRY32
    {
        public uint dwSize, cntUsage, th32ProcessID; public IntPtr th32DefaultHeapID; public uint th32ModuleID, cntThreads, th32ParentProcessID; public int pcPriClassBase; public uint dwFlags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string szExeFile;
    }
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32FirstW(IntPtr h, ref PROCESSENTRY32 e);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool Process32NextW(IntPtr h, ref PROCESSENTRY32 e);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
}

/// 別的程序的命令列（NtQueryInformationProcess ProcessCommandLineInformation＝60，Windows 8.1 起；不用 WMI，快）。讀不到回 null
static class ProcCmd
{
    public static string? Read(int pid)
    {
        var h = OpenProcess(0x1000 /*PROCESS_QUERY_LIMITED_INFORMATION*/, false, pid);
        if (h == IntPtr.Zero) return null;
        try
        {
            int len = 4096;
            for (int attempt = 0; attempt < 3; attempt++)
            {
                var buf = Marshal.AllocHGlobal(len);
                try
                {
                    int st = NtQueryInformationProcess(h, 60, buf, len, out var need);
                    if (st == 0)
                    {
                        var us = Marshal.PtrToStructure<UNICODE_STRING>(buf);
                        return us.Buffer == IntPtr.Zero ? null : Marshal.PtrToStringUni(us.Buffer, us.Length / 2);
                    }
                    if (need <= len) return null;
                    len = need;
                }
                finally { Marshal.FreeHGlobal(buf); }
            }
            return null;
        }
        catch { return null; }
        finally { CloseHandle(h); }
    }

    [StructLayout(LayoutKind.Sequential)] struct UNICODE_STRING { public ushort Length, MaximumLength; public IntPtr Buffer; }
    [DllImport("ntdll.dll")] static extern int NtQueryInformationProcess(IntPtr h, int cls, IntPtr buf, int len, out int ret);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
}
