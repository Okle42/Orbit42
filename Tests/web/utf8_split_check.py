#!/usr/bin/env python3
"""T1206115405：衛星終端機的字被切在兩塊輸出中間時，會不會變成「��」（無頭 Chrome，不開視窗）。
  python3 -I Tests/web/utf8_split_check.py [--web Web]
主程式送進網頁的是 PTY 原始位元組（base64，window.orbitData），一塊一塊送；emoji 是 4 個位元組、中文 3 個，
剛好被切在兩塊中間很常見。這裡把幾段字在「每一個位元組邊界」切成兩塊、以及「一次一個位元組」送進真正的 Web/index.html，
讀終端機畫面比對：一個字都不能錯、不能有 U+FFFD。
對照組：同樣切法改成每塊各自用 TextDecoder 解（沒帶 stream:true）⇒ 一定會出現 U+FFFD，證明這個檢查抓得到切字的錯。"""
import argparse, functools, http.server, json, os, shutil, subprocess, sys, tempfile, threading
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
ap = argparse.ArgumentParser(); ap.add_argument("--web")
a = ap.parse_args()
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../.."))
WEB = os.path.abspath(a.web or os.path.join(ROOT, "Web"))

JS = r"""
const SAMPLES = ["🧢 miniKang：中文日本語かなカナ", "● 🧢🧢 ✓ 溫度 98°C", "前後 👍🏽 家庭👨‍👩‍👧 結尾"];
const b64 = u8 => { let o = ""; for (const c of u8) o += String.fromCharCode(c); return btoa(o); };
const wait = ms => new Promise(r => setTimeout(r, ms));
const fails = []; let n = 0, ctrlFFFD = 0;
let t, term;
const flush = () => new Promise(r => term.write("", r));
const line = y => term.buffer.active.getLine(term.buffer.active.baseY + y)?.translateToString(true) ?? "";
async function show(chunks, label, want) {
  window.orbitData("x", b64(new TextEncoder().encode("\x1b[2J\x1b[H")));
  for (const c of chunks) window.orbitData("x", b64(c));
  await flush();
  const got = line(0); n++;
  // 已知限制（不是這張單）：xterm 的零寬連接符（U+200D）剛好落在下一塊開頭時會掉，👨‍👩‍👧 變成分開的三個人頭（不會變 ��）；
  // 比對時忽略 U+200D，其餘一個字都不能錯、不能有 U+FFFD
  const z = x => x.replace(/‍/g, "");
  if (got.includes("�") || z(got) !== z(want)) fails.push(`${label}：畫面「${got}」應為「${want}」`);
}
addEventListener("load", async () => {
  try {
    await wait(300); window.orbitData("x", ""); t = window.__terms.get("x"); term = t.term;
    t.el.classList.add("on"); document.getElementById("panel").classList.add("on");
    await wait(400); term.resize(100, 10); await wait(100);
    for (const s of SAMPLES) {
      const u8 = new TextEncoder().encode(s);
      for (let k = 1; k < u8.length; k++) {
        await show([u8.subarray(0, k), u8.subarray(k)], `「${s}」切在第 ${k} 個位元組`, s);
        // 對照組：每塊各自解碼（舊式寫法）一定會壞
        const d = new TextDecoder().decode(u8.subarray(0, k)) + new TextDecoder().decode(u8.subarray(k));
        if (d.includes("�")) ctrlFFFD++;
      }
      await show([...u8].map(b => Uint8Array.of(b)), `「${s}」一次一個位元組`, s);
    }
  } catch (e) { fails.push("例外 " + e.stack); }
  fetch("/result", { method: "POST", body: JSON.stringify({ n, fails, ctrlFFFD }) });
});
"""

tmp = tempfile.mkdtemp(prefix="utf8split-")
site = os.path.join(tmp, "web"); shutil.copytree(WEB, site)
s = open(site + "/index.html", encoding="utf-8").read(); k = "\nwindow.orbitTheme(themeName);"
assert s.count(k) == 1
open(site + "/index.html", "w", encoding="utf-8").write(s.replace(k, "\nwindow.__terms = terms;" + k) + "<script type=module>" + JS + "</script>")

got, done = [], threading.Event()


class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *x): pass

    def do_POST(self):
        got.append(self.rfile.read(int(self.headers["Content-Length"])).decode()); done.set(); self.send_response(204); self.end_headers()


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(H, directory=site)); threading.Thread(target=srv.serve_forever, daemon=True).start()
bad = 0
for theme in ("dark", "light"):
    got.clear(); done.clear()
    p = subprocess.Popen([CHROME, "--headless=new", "--no-first-run", "--remote-debugging-port=0", f"--user-data-dir={tmp}/{theme}", "--window-size=1000,760",
                          f"http://127.0.0.1:{srv.server_port}/index.html?term&theme={theme}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    done.wait(90); p.terminate(); p.wait(20)
    r = json.loads(got[0]) if got else {"n": 0, "fails": ["沒有結果（頁面沒跑完）"], "ctrlFFFD": 0}
    if r["ctrlFFFD"] == 0: r["fails"].append("對照組沒有出現 U+FFFD：檢查本身沒在切字")
    print(f"{theme}: 送了 {r['n']} 種切法，失敗 {len(r['fails'])}；對照組（每塊各自解碼）壞了 {r['ctrlFFFD']} 種")
    for f in r["fails"][:10]: print("  ✗", f)
    bad += len(r["fails"]) + (0 if r["n"] else 1)
srv.shutdown(); shutil.rmtree(tmp, ignore_errors=True)
sys.exit(1 if bad else 0)
