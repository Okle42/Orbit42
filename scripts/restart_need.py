#!/usr/bin/env python3
"""這次換包要不要重開 Orbit42（T1208193927 ③，Keng 12-08：「改好就分別裝」不變，但能不重開就不重開）。
  restart_need.py [--running <commit>] [--new <commit>] [--app 已裝的.app] [--json]
    沒給 --running：找執行中的 Orbit42 程序，讀它「實際在跑的那一包」的 OrbitGitCommit（build_app 換包後舊包搬到 old-apps，程序還在用舊包）
    沒給 --new：用已裝的 App（--app）的 OrbitGitCommit
  印第一行「這次需要重開：…」或「這次不需要重開：…」，後面幾行是各類改動。exit 0＝不需要、10＝需要
規則（看兩個 commit 之間改了哪些檔）：
  ・App 本體（Sources/Orbit42、Engine/Sources/Orbit42App、Cool42Core／CSMC／orbit-cool、Package.swift、Support 的 plist、圖示、assemble_app.sh）⇒ 要重開
  ・Orbit42Core：App 也連進去 ⇒ 看改到的（型別, 函式）有沒有（經過 Core 裡互相呼叫）被 App 用到；用到才要重開。看不準一律算用到
  ・orbit 指令（Engine/Sources/orbit、scripts/orbit-web）⇒ build_app 已換 bin/，不用重開
  ・球體網頁 sphere.html 和它載入的檔 ⇒ App 每秒看 sphere.html 有變就自己重載（build_app 換包後碰一下 sphere.html 觸發）
  ・答案卡 ask.html ⇒ App 看到換包自己換新版；工作視窗 work.* ⇒ 新開的視窗就是新版；Markdown／面板頁 ⇒ 下次打開就是新版
  ・衛星終端機網頁（Web/index.html、clawd_nv.js、phone_banner.js、vendor/）⇒ 沒有自己重載的機制（重載會斷終端機畫面）⇒ 要重開
  ・測試、文件、其他腳本、3D 轉檔腳本（用到才跑）⇒ 不用重開
  ・看不出是哪一類的檔 ⇒ 當成要重開
"""
import argparse, ctypes, json, os, plistlib, re, subprocess, sys

HOME = os.path.expanduser("~")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BOARD_WEB = "Engine/windows/Orbit42.Engine.Win/Board/Web/"
CORE = "Engine/Sources/Orbit42Core/"
APP_SRC = ["Sources/Orbit42/", "Engine/Sources/Orbit42App/"]
APP_BODY = APP_SRC + ["Engine/Sources/Cool42Core/", "Engine/Sources/CSMC/", "Engine/Sources/orbit-cool/", "Package.swift", "Package.resolved",
                      "Support/Info.plist", "Support/Orbit42.entitlements", "Support/ai.okle42.orbit42.coolguard.plist", "assets/Orbit42.icon/", "assets/Orbit42-dark.png", "assets/Orbit42-light.png",
                      "scripts/assemble_app.sh"]
CLI = ["Engine/Sources/orbit/", "scripts/orbit-web"]
# 打包時排除、根本不會進 App 的球體資料夾檔（assemble_app.sh 的 rsync --exclude）
BOARD_EXCLUDED = re.compile(r"^(bench/|office\.(html|js|css)$|office-w6\.js$|kit\.js$|demo-data\.js$|scene/|ui/|.*\.md$)")
SAT_LIVE = re.compile(r"^(index\.html|clawd_nv\.js|phone_banner\.js|vendor/)")
ON_DEMAND = ["Support/convert/", "Engine/scripts/flow_audit.py"]
NO_APP = re.compile(r"^(windows/|Tests/|Engine/Tests/|docs/|telemetry/|\.github/|\.claude/|\.gitignore$|.*\.md$|scripts/|Engine/scripts/|Engine/windows/(?!Orbit42\.Engine\.Win/Board/Web/))")


def git(*a):
    r = subprocess.run(["git", "-C", ROOT, *a], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None


def commit_of(bundle):
    try:
        return plistlib.load(open(bundle + "/Contents/Info.plist", "rb")).get("OrbitGitCommit") or None
    except Exception:
        return None


def running_bundle(app):
    """執行中的 Orbit42 實際在用的那一包（proc_pidpath 會跟著改名，換包後指到 old-apps 裡的舊包）"""
    # 程序的指令列（ps）換包後還是原本的安裝路徑；proc_pidpath 才會指到 old-apps 裡實際在用的那一包
    exes = {app.rstrip("/") + "/Contents/MacOS/Orbit42", os.path.realpath(app) + "/Contents/MacOS/Orbit42"}
    lp = ctypes.CDLL("/usr/lib/libproc.dylib")
    ps = subprocess.run(["ps", "-axo", "pid=,command="], capture_output=True, text=True).stdout
    for line in ps.splitlines():
        pid, _, cmd = line.strip().partition(" ")
        if cmd.strip() not in exes:
            continue
        b = ctypes.create_string_buffer(4096)
        if lp.proc_pidpath(int(pid), b, 4096) > 0:
            p = os.path.realpath(b.value.decode(errors="replace"))
            return p[: -len("/Contents/MacOS/Orbit42")], int(pid)
    return None, None


# MARK: Orbit42Core 改動有沒有影響 App

TYPE_KW = re.compile(r"\b(?:struct|enum|class|protocol|extension|actor)\s+([A-Za-z_]\w*)")
MEMBER_KW = re.compile(r"\b(?:func|var|let|case|typealias)\s+([A-Za-z_]\w*)|\b(init|subscript)\s*[(<?!]")


def blank(text, keep_strings=False):
    """字串（一般、#"…"# raw、三引號多行）和註解換成空白，換行留著：裡面的大括號、關鍵字不算。
    keep_strings：只拿掉註解（比對「有沒有真的改」用：字串改了也是改）"""
    out, i, n = [], 0, len(text)
    while i < n:
        c = text[i]
        if text.startswith("//", i):
            j = text.find("\n", i); j = n if j < 0 else j
            out.append(" " * (j - i)); i = j; continue
        if text.startswith("/*", i):
            j = text.find("*/", i + 2); j = n if j < 0 else j + 2
            out.append(re.sub(r"[^\n]", " ", text[i:j])); i = j; continue
        m = re.match(r'(#*)("""|")', text[i:i + 8])
        if m and (m.group(1) or c == '"'):
            hashes, q = m.group(1), m.group(2)
            close = q + hashes
            j = i + len(m.group(0))
            while j < n:
                if not hashes and text[j] == "\\": j += 2; continue
                if text.startswith(close, j): j += len(close); break
                if q == '"' and text[j] == "\n": break
                j += 1
            out.append(text[i:j] if keep_strings else '""' + re.sub(r"[^\n]", " ", text[i:j])[2:]); i = j; continue
        out.append(c); i += 1
    return "".join(out)


STATIC = set()      # (型別, 成員) 是 static／class 的：別的型別一定寫成 型別.成員 才叫得到


def owners(text):
    """每一行 → (型別, 成員)。成員＝這行所在的函式／屬性（裡面的區域變數不算，算它所在的函式）；型別層級的其他行記成 *。
    只認大括號（字串、註解先拿掉）；算錯只會讓範圍變大 ⇒ 偏向要重開"""
    out, stack, pending = [], [], None      # stack: (kind, name)；kind = type／body／block
    for code in blank(text).split("\n"):
        t, m = TYPE_KW.search(code), MEMBER_KW.search(code)
        types = [nm for k, nm in stack if k == "type"]
        typ = types[-1] if types else ""
        body = next((nm for k, nm in stack if k == "body"), None)
        if body: own = (typ, body)
        elif t: own = (t.group(1), "*")
        elif m:
            own = (typ, m.group(1) or m.group(2))
            if typ and re.search(r"\b(static|class)\s+(\w+\s+)*(func|var|let)\b", code): STATIC.add(own)
        elif pending and pending[0] == "body": own = (typ, pending[1])      # 多行宣告的後幾行
        else: own = (typ, "*")
        out.append(own if code.strip().strip("{}()[],;").strip() else None)      # 空行、註解、只有括號的行不算改到東西
        if not body:
            if t: pending = ("type", t.group(1))
            elif m: pending = ("body", m.group(1) or m.group(2))
        for ch in code:
            if ch == "{":
                stack.append(pending or ("block", "")); pending = None
            elif ch == "}" and stack:
                stack.pop()
        tail = code.rstrip()
        if pending and "{" not in code and tail and not tail.endswith(("(", ",", "->", "=", ":", "[")) and not re.search(r"\b(where|throws|async|rethrows)$", tail):
            pending = None      # 沒有大括號的宣告（stored let、case、協定裡的 func）到這行就結束
    return out


def same_code(lines):
    """比對用：拿掉存取修飾字、多的空白、空行"""
    return [re.sub(r"\s+", " ", re.sub(r"\b(public|private|internal|fileprivate|open|nonisolated)\s+|@discardableResult\s*", "", x)).strip() for x in lines if x.strip()]


def changed_owners(r, n, files):
    """兩個 commit 之間 Core 改到的 (型別, 成員)，和有沒有任何真的改動（只改 public／註解／空白的不算）"""
    hit, real = set(), False
    for f in files:
        d = git("diff", "-U0", r, n, "--", f) or ""
        to, tn = git("show", f"{r}:{f}") or "", git("show", f"{n}:{f}") or ""
        so, sn = owners(to), owners(tn)
        bo, bn_ = blank(to, keep_strings=True).split("\n"), blank(tn, keep_strings=True).split("\n")
        for h in re.finditer(r"^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", d, re.M):
            a, an = int(h[1]), int(h[2]) if h[2] is not None else 1
            b, bn = int(h[3]), int(h[4]) if h[4] is not None else 1
            if same_code(bo[a - 1:a - 1 + an]) == same_code(bn_[b - 1:b - 1 + bn]): continue      # 只改了 public／private、空白、註解
            real = True
            for i in range(a, a + an):
                if 0 < i <= len(so) and so[i - 1]: hit.add(so[i - 1])
            for i in range(b, b + bn):
                if 0 < i <= len(sn) and sn[i - 1]: hit.add(sn[i - 1])
    return {h for h in hit if h[0] or h[1] != "*"}, real      # 檔案最外層的 import 之類不算


def tok(name):
    return re.compile(r"(?<![A-Za-z0-9_])" + re.escape(name) + r"(?![A-Za-z0-9_])")


def uses(text, typ, mem):
    """這段程式有沒有用到 型別.成員：要同時看得到型別名和成員名（init 看「型別(」；* 看型別名）。沒有型別（檔案最外層）只看成員名"""
    if typ and not tok(typ).search(text): return False
    if mem == "*": return bool(typ)
    if mem == "init": return bool(re.search(r"(?<![A-Za-z0-9_])" + re.escape(typ) + r"\s*\(|\.init\s*\(", text)) if typ else False
    return bool(tok(mem).search(text))


def calls(me, body, typ, mem):
    """型別 me 的某段內文會不會碰到 typ.mem：
    同一個型別：直接叫名字（init 看 Self(／型別(；型別宣告那行改了 ⇒ 整個型別都算）
    別的型別：寫成 typ.mem；或內文看得到 typ、又有 .mem（實體方法 x.mem）；init 看 typ(；型別宣告那行改了 ⇒ 用到 typ 就算"""
    if not typ:
        return bool(tok(mem).search(body)) if mem != "*" else False
    if mem == "*":
        return me == typ or bool(tok(typ).search(body))
    if mem == "init":
        return bool(re.search(r"(?<![A-Za-z0-9_])(" + re.escape(typ) + r"|Self)\s*\(|\.init\s*\(", body)) if me == typ else bool(re.search(r"(?<![A-Za-z0-9_])" + re.escape(typ) + r"\s*\(", body))
    if me == typ:
        return bool(tok(mem).search(body))
    if re.search(r"(?<![A-Za-z0-9_])" + re.escape(typ) + r"\s*\.\s*" + re.escape(mem) + r"(?![A-Za-z0-9_])", body): return True
    if (typ, mem) in STATIC: return False
    return bool(tok(typ).search(body)) and bool(re.search(r"\.\s*" + re.escape(mem) + r"(?![A-Za-z0-9_])", body))


def core_index(n):
    """Core 每個 (型別, 成員) → (內文, 所在檔全文)：追 Core 裡誰呼叫誰"""
    idx = {}
    for f in (git("ls-tree", "-r", "--name-only", n, CORE) or "").split():
        if not f.endswith(".swift"): continue
        text = git("show", f"{n}:{f}") or ""
        for line, own in zip(blank(text).split("\n"), owners(text)):      # 內文不含註解、字串
            if own: e = idx.setdefault(own, ([], text)); e[0].append(line)
    return {k: ("\n".join(v[0]), v[1]) for k, v in idx.items()}


def app_files(n):
    out = []
    for d in APP_SRC:
        for f in (git("ls-tree", "-r", "--name-only", n, d) or "").split():
            if f.endswith(".swift"): out.append((f, git("show", f"{n}:{f}") or ""))
    return out


def core_reaches_app(r, n, files):
    seeds, real = changed_owners(r, n, files)
    if not real:
        return False, "只改了 public／private、註解或空白"
    if not seeds:
        return True, "看不出改了哪個宣告"
    idx = core_index(n)
    reach, frontier = set(seeds), set(seeds)
    while frontier:
        nxt = set()
        for own, (body, ftext) in idx.items():
            if own in reach or own[1] == "*": continue
            for typ, mem in frontier:
                if calls(own[0], body, typ, mem): nxt.add(own); break
        reach |= nxt; frontier = nxt
        if len(reach) > 600: return True, "Core 裡牽動太多地方，看不準"
    used = []
    for f, text in app_files(n):
        code = blank(text)
        for typ, mem in reach:
            if calls("‹App›", code, typ, mem): used.append((f, f"{typ}.{mem}" if typ and mem != "*" else (typ or mem)))
    if used:
        names = sorted({u for _, u in used})
        return True, "App 用到改過的 Core：" + "、".join(names[:5]) + ("…" if len(names) > 5 else "") + f"（{os.path.basename(used[0][0])} 等）"
    shown = sorted({f"{t}.{m}" if t and m != "*" else (t or m) for t, m in seeds})
    return False, "改到的 Core（" + "、".join(shown[:5]) + ("…" if len(shown) > 5 else "") + "）App 沒用到"


# MARK: 判斷

def decide(r, n):
    if not r:
        return True, "執行中那一包沒記是哪個 commit，看不出差多少", [], False
    if r == n:
        return False, "執行中的就是這一版", [], False
    if git("cat-file", "-e", r + "^{commit}") is None or git("cat-file", "-e", n + "^{commit}") is None:
        return True, f"這個 repo 找不到 {r[:7]} 或 {n[:7]}，看不出差多少", [], False
    files = [f for f in (git("diff", "--name-only", r, n) or "").split("\n") if f]
    need, notes, touch = [], [], False
    core = [f for f in files if f.startswith(CORE)]
    groups = {}
    for f in files:
        if f.startswith(CORE): continue
        if any(f == p or f.startswith(p) for p in APP_BODY): k = ("App 本體", True)
        elif any(f == p or f.startswith(p) for p in CLI): k = ("orbit 指令（build_app 已換 bin/）", False)
        elif f.startswith(BOARD_WEB):
            rel = f[len(BOARD_WEB):]
            if BOARD_EXCLUDED.match(rel): k = ("不進 App 的球體開發檔", False)
            elif rel == "ask.html": k = ("答案卡 ask.html（App 看到換包自己換新版）", False)
            elif rel.startswith("work."): k = ("工作視窗 work.*（新開的視窗就是新版）", False)
            else: k = ("球體網頁（App 自己重載 sphere.html）", False); touch = True
        elif f.startswith("Web/"):
            rel = f[len("Web/"):]
            if SAT_LIVE.match(rel): k = ("衛星終端機網頁（沒有自己重載的機制）", True)
            else: k = ("Markdown／面板頁（下次打開就是新版）", False)
        elif any(f.startswith(p) for p in ON_DEMAND): k = ("轉檔／稽核腳本（用到才跑）", False)
        elif NO_APP.match(f): k = ("測試、文件、腳本（不在 App 裡）", False)
        else: k = ("看不出是哪一類（當成要重開）", True)
        groups.setdefault(k, []).append(f)
    if core:
        hit, why = core_reaches_app(r, n, core)
        groups[(f"Orbit42Core：{why}", hit)] = core
    for (label, nd), fs in groups.items():
        line = f"・{'要重開' if nd else '不用重開'}｜{label}：" + "、".join(os.path.basename(x) for x in fs[:5]) + (f" 等 {len(fs)} 個" if len(fs) > 5 else "")
        (need if nd else notes).append(line)
    if need:
        return True, need[0].split("｜", 1)[1], need + notes, touch
    kinds = sorted({l.split("｜", 1)[1].split("：")[0].split("（")[0] for l in notes})
    return False, ("只動到 " + "、".join(kinds)) if notes else "沒有改到檔案", notes, touch


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--running"); ap.add_argument("--new"); ap.add_argument("--json", action="store_true")
    ap.add_argument("--apply", action="store_true", help="不用重開、但球體載入的檔改了 ⇒ 碰一下 sphere.html 讓 App 自己重載（build_app 換包後用）")
    ap.add_argument("--app", default=os.environ.get("ORBIT_BUILD_APP") or os.environ.get("ORBIT_RESTART_APP") or HOME + "/Applications/Orbit42.app")
    a = ap.parse_args()
    n = a.new or commit_of(a.app)
    pid = None
    if a.running:
        r = a.running
    else:
        b, pid = running_bundle(a.app)
        if not b:
            why = "Orbit42 沒在跑（下次打開就是新版）"
            print(json.dumps(dict(need=False, why=why, lines=[], touchSphere=False), ensure_ascii=False) if a.json else "這次不需要重開：" + why)
            return 0
        r = commit_of(b)
    full = lambda c: (git("rev-parse", "--verify", "-q", c + "^{commit}") or "").strip() or c
    if not n:
        need, why, lines, touch = True, "已裝的 App 沒記是哪個 commit", [], False
    else:
        r, n = (full(r) if r else r), full(n)
        need, why, lines, touch = decide(r, n)
    touched = False
    if a.apply and touch and not need:
        # 球體載入的檔改了：碰一下已裝包裡的 sphere.html，執行中的 App 每秒看它的修改時間，有變就自己重載球體（不重開）。只改時間，簽章不受影響
        f = a.app + "/Contents/Resources/Web/sphere.html"
        if os.path.exists(f): os.utime(f, None); touched = True
    if a.json:
        print(json.dumps(dict(need=need, why=why, lines=lines, running=r, new=n, pid=pid, touchSphere=touch, touched=touched), ensure_ascii=False))
    else:
        print(("這次需要重開：" if need else "這次不需要重開：") + why + f"（執行中 {(r or '?')[:7]} → 新版 {(n or '?')[:7]}）")
        for l in lines: print("  " + l)
        if touched: print("  ・已碰一下 sphere.html：執行中的 Orbit42 一秒內自己重載球體")
    return 10 if need else 0


if __name__ == "__main__":
    sys.exit(main())
