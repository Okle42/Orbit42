#!/usr/bin/env python3
"""答案卡浮層（ask.html）自動檢查：假題目＋無頭 Chrome，不開視窗、不連任何 session。
  python3 -I Tests/web/ask_float_check.py [--shots 資料夾]"""
import argparse, functools, html, http.server, json, os, re, subprocess, sys, tempfile, threading, shutil
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
ap = argparse.ArgumentParser(); ap.add_argument("--shots"); a = ap.parse_args()
WEB = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../Engine/windows/Orbit42.Engine.Win/Board/Web"))

JS = r"""
const P = new URLSearchParams(location.search), CASE = P.get("case"), fails = []; let n = 0, name = "";
const ok = (c, m) => { n++; if (!c) fails.push(name + "：" + m); }, wait = ms => new Promise(r => setTimeout(r, ms));
const posted = k => askPosted.filter(x => x.action === k), sends = () => askPosted.filter(x => x.action === "answer" || x.action === "permit");
const Q = (sid, id, o = {}) => ({ status: "需要你", sessionId: sid, askId: id, name: o.name || "測試 " + sid, ask: o.ask || "要怎麼做 " + id + "？", options: o.options || ["好，照做（建議）", "先不要", "改天", "取消"], ago: 2, ...o });
const up = (...team) => askUpdate({ team }), S = () => askState(), el = s => document.querySelector(s);
const ev = (t, type, o = {}) => t.dispatchEvent(new (type.startsWith("pointer") ? PointerEvent : type.startsWith("key") ? KeyboardEvent : MouseEvent)(type, { bubbles: true, cancelable: true, button: 0, detail: 1, ...o }));
const press = t => { ev(t, "pointerdown"); ev(t, "mousedown"); }, release = t => { ev(t, "pointerup"); ev(t, "click"); };
const tap = t => { press(t); release(t); };
const key = (k, o = {}, t = document.body) => ev(t, "keydown", { key: k, ...o });
const opt = k => document.querySelectorAll(".opt")[k];
async function fresh(t, ...qs) { name = t; document.activeElement.blur(); up(); await wait(1700); ok(!S().ghost && !S().undo && !S().visible.length && !S().sent.length, "上一個測試沒清乾淨 " + JSON.stringify(S())); seen.clear(); want = null; up(...qs); await wait(560); askPosted.length = 0; }
async function checks() {
  await fresh("不搶鍵盤", Q("s1", "A")); ok(S().open && S().cur === "s1|a:A", "應該顯示"); ok(!S().armed, "跳出時不可收鍵盤");
  for (const k of ["1", "2", "Enter", "Escape"]) key(k); ok(!S().undo && S().open, "沒點過卡片，按鍵不可作答");
  tap(el(".sum").parentNode); ok(S().armed, "點卡片後才收鍵盤"); window.dispatchEvent(new Event("blur")); ok(!S().armed, "失焦要失效"); key("1"); ok(!S().undo, "失焦後數字不可作答");
  tap(el("#card")); key("1", { isComposing: true }); key("Enter", { keyCode: 229 }); key("1", { repeat: true }); key("1", { metaKey: true }); ok(!S().undo, "組字、重複、帶修飾鍵不可作答");
  document.dispatchEvent(new CompositionEvent("compositionend")); key("Enter"); ok(!S().undo, "組字剛結束的 Enter 不可作答"); await wait(200);
  key("2"); ok(S().undo === "s1|a:A", "點過卡片後數字可作答"); ok(!sends().length, "3 秒內還沒真的送"); ok(!S().armed, "送出後解除鍵盤");
  tap(el("[data-undo]")); ok(!S().undo && S().cur === "s1|a:A" && S().visible.length === 1, "復原"); await wait(3200); ok(!sends().length, "復原後不可送");

  await fresh("滑鼠作答", Q("s1", "A")); tap(opt(2)); ok(S().undo === "s1|a:A", "點選項"); ok(posted("askFocusBack").length === 1, "滑鼠答完還焦點"); await wait(3100);
  ok(sends().length === 1 && sends()[0].option === "改天" && sends()[0].askId === "A" && sends()[0].sessionId === "s1", "送一次、帶題目 id " + JSON.stringify(sends()));
  up(Q("s1", "A")); ok(!S().visible.length, "送出中不再顯示"); up(); ok(!S().sent.length, "題目拿掉＝送到");

  await fresh("換題 0.5 秒", Q("s1", "A"), Q("s2", "B")); tap(opt(0)); ok(S().cur === "s2|a:B", "接下一題"); tap(opt(0)); ok(S().visible.length === 1, "剛換題的點擊不算"); ok(S().undo === "s1|a:A", "沒有多送");
  key("1"); ok(S().undo === "s1|a:A", "剛換題按鍵不算"); press(opt(0)); await wait(560); release(opt(0)); ok(S().visible.length === 1, "按下那刻還沒過 0.5 秒也不算"); tap(opt(1)); ok(S().undo === "s2|a:B", "過了 0.5 秒可以"); ok(!sends().length, "按第二題時第一題不提早送"); await wait(3100); ok(sends().map(x => x.askId).join() === "A,B", "各自滿 3 秒、各一次 " + sends().map(x => x.askId));

  await fresh("按下後換題", Q("s1", "A"), Q("s2", "B")); const b0 = opt(0); press(b0); up(Q("s2", "B")); ev(b0, "pointerup"); ev(opt(0), "click"); await wait(50); ok(!S().undo, "按下到放開中間題目沒了，不可作答");
  await fresh("新題不換掉正在看的", Q("s2", "B")); const pn = pos(); up(Q("s1", "A"), Q("s2", "B"), Q("s3", "C")); ok(S().cur === "s2|a:B", "還是原本那題"); ok(pos() === pn, "新題進來選項不可移動"); ok(el(".nav").textContent.includes("1/3"), "顯示 1/3 " + el(".nav").textContent);
  tap(el('[data-nav="1"]')); ok(S().cur !== "s2|a:B" && S().locked, "換下一題並鎖住"); ok(S().armed, "自己按換題還是可用鍵盤"); key("1"); ok(!S().undo, "鎖住時按鍵不算");

  // 11-29 T1129230208：框外左右大箭頭、← → 切題、補充說明框裡的 ← → 照常、沒點過卡片不搶鍵、右上角沒有小按鈕
  await fresh("左右大箭頭", Q("s1", "A"));
  const vis = e => getComputedStyle(e).visibility === "visible" && getComputedStyle(e).display !== "none";
  ok(!vis(el("#prevQ")) && !vis(el("#nextQ")), "單題不顯示箭頭"); ok(!el(".top button"), "右上角沒有小按鈕");
  const w1 = el("#wrap").getBoundingClientRect().width, p1 = pos();
  up(Q("s1", "A"), Q("s2", "B"), Q("s3", "C")); await wait(560);
  ok(vis(el("#prevQ")) && vis(el("#nextQ")), "多題顯示兩顆箭頭"); ok(el("#wrap").getBoundingClientRect().width === w1 && pos() === p1, "多題進來卡片寬度、選項位置不變");
  ok(!el(".top button") && el(".nav").textContent === "1/3", "右上角只留頁碼 " + el(".nav").textContent);
  const bx = el("#box").getBoundingClientRect(), lb = el("#prevQ").getBoundingClientRect(), rb = el("#nextQ").getBoundingClientRect();
  ok(lb.left >= bx.left && rb.right <= bx.right, "箭頭在卡片框內（T1130003212）");
  const ob = [...document.querySelectorAll(".opt,.q,.free")].map(e => e.getBoundingClientRect());
  ok(ob.every(o => lb.right <= o.left && rb.left >= o.right), "箭頭不蓋題目、選項、補充框");
  const as = getComputedStyle(el("#nextQ")); ok(as.borderTopWidth === "0px" && /rgba\(0, 0, 0, 0\)|transparent/.test(as.backgroundColor), "沒有底框外框 " + as.borderTopWidth + " " + as.backgroundColor);
  ok(Math.abs((lb.top + lb.height / 2) - (bx.top + bx.height / 2)) < 2 && lb.height >= 60 && lb.width >= 22, "垂直置中、夠大 " + JSON.stringify([lb.width, lb.height]));
  ok(el("#prevQ").disabled && !el("#nextQ").disabled, "第一題：左邊變淡點不了");
  ok(JSON.parse(sized).shapes.length === 0 && JSON.parse(sized).w === w1, "點擊範圍＝整張卡片、寬度沒變（不再預留兩側）");
  tap(el("#prevQ")); ok(S().cur === "s1|a:A", "第一題再按左邊不動");
  tap(el("#nextQ")); ok(S().cur === "s2|a:B" && el(".nav").textContent === "2/3", "右箭頭到第 2 題");
  await wait(560); key("ArrowRight"); ok(S().cur === "s3|a:C", "→ 到第 3 題"); ok(el("#nextQ").disabled && !el("#prevQ").disabled, "最後一題：右邊變淡");
  await wait(560); key("ArrowRight"); ok(S().cur === "s3|a:C", "最後一題按 → 不繞回第一題");
  key("ArrowLeft"); ok(S().cur === "s2|a:B", "← 回第 2 題");
  await wait(560); const tx = el("textarea"); press(tx); tx.focus(); tx.value = "abc"; tx.setSelectionRange(3, 3); key("ArrowLeft", {}, tx); ok(S().cur === "s2|a:B", "補充說明框裡 ← 不切題"); tx.blur();
  await wait(560); key("1"); ok(S().undo === "s2|a:B", "數字鍵照舊作答"); await wait(3100);
  await fresh("沒點過卡片不搶 ← →", Q("s1", "A"), Q("s2", "B")); ok(!S().armed, "還沒點卡片"); key("ArrowRight"); ok(S().cur === "s1|a:A", "沒點過卡片按 → 不切題（鍵留給終端機）");
  await fresh("只剩一題箭頭收起", Q("s1", "A"), Q("s2", "B")); up(Q("s1", "A")); await wait(560); ok(!vis(el("#prevQ")) && !vis(el("#nextQ")), "剩一題箭頭藏起");

  // 11-30 T1130000014：↑ ↓ 選答案、Enter 送目前選的；箭頭顏色深綠淺紅（--pk）
  await fresh("上下選答案", Q("s1", "A", { options: ["甲", "乙（建議）", "丙", "丁"] }), Q("s2", "B"));
  const padAt = () => [...document.querySelectorAll(".opt")].findIndex(b => b.classList.contains("pad"));
  key("ArrowDown"); ok(padAt() === -1, "沒點過卡片按 ↓ 不動（鍵留給終端機）");
  tap(el("#card .tag")); await wait(560); ok(S().armed, "點過卡片");
  key("ArrowDown"); ok(padAt() === 2, "↓ 從建議（第 2 個）往下到第 3 個 " + padAt());
  key("ArrowDown"); key("ArrowDown"); ok(padAt() === 3, "到最後一個就停");
  key("ArrowUp"); key("ArrowUp"); key("ArrowUp"); key("ArrowUp"); ok(padAt() === 0, "↑ 到第一個就停");
  const tq = el("textarea"); press(tq); tq.focus(); key("ArrowDown", {}, tq); ok(padAt() === 0, "補充說明框裡 ↓ 不動選取"); tq.blur();
  key("ArrowRight"); ok(S().cur === "s2|a:B" && padAt() === -1, "換題選取回到建議");
  key("ArrowLeft"); ok(S().cur === "s1|a:A" && padAt() === -1, "換回來也是建議");
  await wait(560); key("Enter"); ok(S().undo === "s1|a:A", "沒動過 Enter＝建議"); await wait(3100);
  ok(sends().length === 1 && sends()[0].option === "乙", "送的是建議「乙」 " + JSON.stringify(sends().map(x => x.option)));
  await fresh("Enter 送目前選的", Q("s1", "A", { options: ["甲", "乙（建議）", "丙", "丁"] }));
  tap(el("#card .tag")); await wait(560); key("ArrowDown"); key("ArrowDown"); key("Enter"); await wait(3100);
  ok(sends().length === 1 && sends()[0].option === "丁", "選到第 4 個 Enter 送「丁」 " + JSON.stringify(sends().map(x => x.option)));
  await fresh("數字鍵照舊", Q("s1", "A", { options: ["甲", "乙（建議）", "丙", "丁"] }));
  tap(el("#card .tag")); await wait(560); key("ArrowDown"); key("1"); await wait(3100); ok(sends().length === 1 && sends()[0].option === "甲", "選取在丙、按 1 送甲");
  await fresh("箭頭顏色", Q("s1", "A"), Q("s2", "B"));
  const pk = () => getComputedStyle(document.documentElement).getPropertyValue("--pk").trim().toLowerCase();
  for (const th of ["dark", "light"]) {
    askTheme(th); await wait(50);
    const want = th === "dark" ? "rgb(79, 195, 106)" : "rgb(215, 38, 27)", L = getComputedStyle(el("#prevQ")), R = getComputedStyle(el("#nextQ"));
    ok(R.color === want, th + " 右箭頭 " + R.color);
    ok(L.color === want && +L.opacity < 0.5 && +R.opacity === 1, th + " 第一題左箭頭同色變淡 " + L.color + " " + L.opacity);
  }
  askTheme("dark");

  await fresh("看到一半被答掉", Q("s1", "A"), Q("s2", "B")); up(Q("s2", "B")); ok(S().ghost && (el("#over .st")?.textContent || "").includes("已經在別處"), "要明講"); ok(getComputedStyle(el(".opts")).pointerEvents === "none", "按鈕停用"); tap(el("#card")); key("1"); ok(!S().undo && !S().armed, "不可作答");
  await wait(1600); ok(S().cur === "s2|a:B" && S().locked, "自動換下一題並鎖住"); tap(opt(0)); ok(!S().undo, "換過去那一下不算");
  await fresh("打字中被答掉", Q("s1", "A"), Q("s2", "B")); const ta = el("textarea"); press(ta); ta.focus(); ta.value = "打到一半"; ev(ta, "input"); up(Q("s2", "B")); await wait(1700); ok(S().ghost && el("textarea") === ta && ta.value === "打到一半", "打字中不換題、字還在"); key("Enter", { metaKey: true }, ta); ok(!S().undo, "送不出去"); ta.blur(); await wait(60); ok(S().cur === "s2|a:B", "離開輸入框才換"); ok(el("textarea").value === "", "草稿不可跑到下一題");

  await fresh("草稿照題目", Q("s1", "A")); const t1 = el("textarea"); t1.value = "給 A 的話"; ev(t1, "input"); up(Q("s1", "A2")); await wait(1700); ok(S().cur === "s1|a:A2" && el("textarea").value === "", "同一個 session 換題，草稿不跟過去"); await wait(560); tap(opt(0)); await wait(3100); ok(sends().at(-1).free === "" && sends().at(-1).askId === "A2", "沒有帶到舊草稿");
  await fresh("補充框", Q("s1", "A")); const t2 = el("textarea"); press(t2); t2.focus(); t2.value = "中文"; ev(t2, "input"); key("Enter", {}, t2); ok(!S().undo, "Enter 是換行"); key("Enter", { metaKey: true, isComposing: true }, t2); ok(!S().undo, "組字中 ⌘Enter 不送"); key("1", {}, t2); ok(!S().undo, "打字框裡的數字是字"); up(Q("s1", "A"), Q("s9", "Z")); ok(el("textarea") === t2 && document.activeElement === t2, "新題進來不重畫輸入框"); key("Enter", { metaKey: true }, t2); ok(S().undo === "s1|a:A", "⌘Enter 送"); ok(!posted("askFocusBack").length, "鍵盤送的不把焦點還給終端機"); await wait(3100); ok(sends().length === 1 && sends()[0].free === "中文" && !sends()[0].option, "只送補充");

  await fresh("復原期間題目沒了", Q("s1", "A")); tap(opt(0)); up(); await wait(3200); ok(!sends().length && el("#over").textContent.includes("沒有送出"), "不送並明講 " + el("#over").textContent);
  await fresh("復原期間內容變了", Q("s1", "A")); tap(opt(0)); up(Q("s1", "A", { options: ["部署", "刪掉", "x", "y"] })); await wait(3200); ok(!sends().length, "選項變了不送"); ok(S().visible.length === 1, "題目放回來");
  await fresh("選項變了要鎖", Q("s1", "A")); tap(el("#card")); up(Q("s1", "A", { options: ["部署", "刪掉", "x", "y"] })); tap(opt(0)); key("1"); ok(!S().undo, "剛變的選項 0.5 秒內不算");
  for (const st of ["sending", "unsure"]) { await fresh("狀態 " + st, Q("s1", "A", { askState: st })); ok(!!el("#over .st"), "要顯示"); tap(el("#card")); key("1"); ev(opt(0), "pointerdown"); ev(opt(0), "click"); ok(!S().undo, "不可按"); }
  await fresh("沒送出要放回來", Q("s1", "A")); tap(opt(0)); await wait(3100); askResult("s1", "A", "「x」這題已經答過或已收掉，沒有送出"); ok(S().visible.length === 1 && (el("#over .st")?.textContent || "").includes("沒有送出"), "放回來並明講");
  await fresh("送出後沒下文", Q("s1", "A")); tap(opt(0)); await wait(3100); up(Q("s1", "A")); ok(!S().visible.length, "先不顯示"); up(Q("s1", "A", { askState: "unsure" })); ok(S().visible.length === 1, "變成沒確認到就放回來");

  await fresh("點標題", Q("s1", "A"), Q("s2", "B")); tap(el(".top .nm")); ok(posted("focus").length === 1 && posted("focus")[0].sessionId === "s1" && !S().open && !S().undo, "只跳、縮成一條"); ok(el("#strip").title.includes("需要你 · 測試 s1"), "條上寫誰 " + el("#strip").textContent); key("1"); key("Enter"); ok(!S().undo, "縮著時按鍵不算"); ok(document.body.classList.contains("mini"), "不消失");
  up(Q("s1", "A"), Q("s2", "B"), Q("s3", "C")); ok(!S().open && el("#strip").title.includes("共 3 題") && el("#strip .n").textContent === "3", "原生端說好之前先不展開，加題數"); tap(el("#strip")); ok(S().open && S().locked && S().armed, "點羅盤展開、鎖住、直接收鍵盤（T1130034649）"); tap(opt(0)); ok(!S().undo, "連點展開那一下不算");
  await fresh("點問題", Q("s1", "A")); if (!S().open) tap(el("#strip")); await wait(560); askPosted.length = 0; tap(el(".q")); ok(posted("focus").length === 1 && !S().undo, "點問題＝跳"); tap(el("#strip")); await wait(560);
  askPosted.length = 0; press(el("textarea")); release(el("textarea")); ok(!posted("focus").length && S().open, "點補充框不跳"); tap(el("[data-later]")); ok(!S().open && document.body.classList.contains("mini"), "稍後再答＝縮成一條"); askShow("s1"); ok(S().open && S().locked, "戰情列叫出");
  await fresh("拖動", Q("s1", "A")); ev(el(".top .nm"), "pointerdown", { screenX: 10, screenY: 10 }); ev(document, "pointermove", { screenX: 40, screenY: 30 }); ev(el(".top .nm"), "pointerup"); ev(el(".top .nm"), "click"); ok(posted("askDrag").map(x => x.phase).join() === "start,move,end" && !posted("focus").length, "拖動不算點"); ok(posted("askDrag")[1].dx === 30, "位移");
  await fresh("鍵盤觸發的 click", Q("s1", "A")); ev(opt(0), "pointerdown"); ev(opt(0), "click", { detail: 0 }); ok(!S().undo, "detail 0 不算"); ok([...document.querySelectorAll("button")].every(b => b.tabIndex === -1), "按鈕不拿焦點");
  await fresh("權限框", { status: "需要你", sessionId: "p1", name: "權限", ask: "要不要讓它執行 Bash", permit: { id: "P1", kind: "tool", tool: "Bash", summary: "ls" }, ago: 0 }); tap(opt(0)); up({ status: "需要你", sessionId: "p1", name: "權限", ask: "要不要讓它執行 Bash", permit: { id: "P2", kind: "tool", tool: "Bash", summary: "rm" }, ago: 0 }); await wait(3200); ok(!sends().length, "換了一張權限框，不可送到新的"); ok(S().cur === "p1|p:P2", "顯示新的那張");
  await fresh("版面", Q("s1", "A", { ask: "很長的問題".repeat(40), options: ["很長的選項".repeat(20), "b".repeat(120), "c", "d"], summary: "摘要".repeat(60) }));
  for (const w of [560, 440, 240]) { askMax(w, 900); await wait(60); const c = el("#card"); ok(c.scrollWidth <= c.clientWidth, w + " 寬不可橫向裁字"); for (const x of c.querySelectorAll(".q,.opt,.sum,.nm")) ok(x.scrollWidth <= x.clientWidth + 1 || getComputedStyle(x).display === "inline", w + " 裁字 " + x.className); ok(JSON.parse(sized).h >= Math.min(c.scrollHeight, 900) - 2, "回報高度夠"); }
  askMax(440, 260); await wait(60); ok(el("#card").getBoundingClientRect().height <= 261 && el("#card").scrollHeight > 261 && getComputedStyle(el("#card")).overflowY === "auto", "矮視窗可以捲到全部");
  const bg = getComputedStyle(el("#box")).backgroundColor; ok(!/rgba/.test(bg), "不透明底 " + bg); up(); await wait(1700); ok(JSON.parse(sized).mode === "hidden" || S().undo, "沒題就收");
  await reviews(); await stacks(); await opens(); await picks(); await roseKeys(); await nextKeys();
}
/* T1125120137 縮起時新題自動展開 */
async function opens() {
  askMax(440, 900);
  askRestore(true); await fresh("新題展開", Q("s1", "A")); await wait(560); tap(el("[data-later]")); ok(!S().open, "縮起"); const w0 = posted("askWant").length;
  up(Q("s1", "A", { ago: 9 })); up(Q("s1", "A", { options: ["x", "y"] })); ok(posted("askWant").length === w0 && !S().open, "同題更新不展開"); askGo(); ok(!S().open, "沒有新題時 askGo 不展開");
  const inp = document.createElement("input"); document.body.append(inp); inp.focus(); up(Q("s2", "B"), Q("s1", "A")); ok(posted("askWant").length === w0 + 1 && !S().open && el("#strip").classList.contains("flash"), "先閃、先問原生端"); key("1"); key("Enter"); ok(!S().undo, "閃的時候按鍵不作答");
  up(Q("s2", "B"), Q("s1", "A"), Q("s3", "C")); up(Q("s3", "C"), Q("s2", "B"), Q("s1", "A")); ok(posted("askWant").length === w0 + 1, "連續進來只問一次、換順序不算");
  askGo(); ok(S().open && S().cur === "s3|a:C" && S().locked && S().armed, "展開最新那題、鎖住、直接收鍵盤（11-30 T1130034649）"); key("1"); key("Enter"); key("1", { isComposing: true }); ok(!S().undo, "展開那 0.5 秒內按鍵不作答"); tap(opt(0)); ok(!S().undo, "展開瞬間的點擊不算"); inp.remove();
  const c0 = S().cur; up(Q("s3", "C"), Q("s2", "B"), Q("s1", "A"), Q("s4", "D")); ok(S().cur === c0, "展開中新題不換掉"); await wait(560); tap(el("[data-later]")); const w1 = posted("askWant").length;
  up(Q("s4", "D"), Q("s3", "C"), Q("s2", "B"), Q("s1", "A")); up(Q("s3", "C"), Q("s1", "A")); up(Q("s3", "C"), Q("s1", "A"), Q("s2", "B")); askGo(); ok(posted("askWant").length === w1 && !S().open, "稍後再答的不再彈（消失又回來也是）");
  up(Q("s3", "C"), Q("s1", "A2"), PM("P7")); ok(posted("askWant").length === w1 + 1, "同一個 session 的新 askId、新權限框都算新題"); up(Q("s3", "C")); askGo(); ok(!S().open, "等的時候被答掉就不展開");
  up(Q("s3", "C"), PM("P8")); askGo(); ok(S().open && S().cur === "pP8|p:P8", "權限框展開"); await wait(560); tap(el(".top .nm")); ok(!S().open && posted("focus").at(-1).sessionId === "pP8", "點標題跳走縮起"); up(Q("s3", "C"), PM("P8"), Q("s5", "E")); askGo(); ok(S().open && S().cur === "s5|a:E", "跳走後新題仍展開");
  await fresh("縮條", Q("s1", "A", { ask: "最新一題的內容很長很長很長很長" }), Q("s2", "B", { ask: "第二題問的是這個很長的內容喔喔喔" })); if (!S().open) tap(el("#strip")); await wait(560); tap(el("[data-later]")); await wait(60); const st = el("#strip"), r = st.getBoundingClientRect();
  ok(JSON.parse(sized).w === Math.ceil(r.width) && JSON.parse(sized).w < 441, "回報的寬＝條的寬 " + sized + " " + r.width); ok(st.title.includes("共 2 題") && st.title.includes("第二題問的") && st.querySelector(".n").textContent === "2" && [...st.querySelectorAll(".dir")].map(x => x.textContent).join("") === "NESW", "題數＋最新一題前幾字 " + st.textContent); { const sh = JSON.parse(sized).shapes, s0 = JSON.stringify(sh); ok(sh.length === 1 && sh[0].length === 24 && sh[0].every(([x, y]) => x >= 0 && y >= 0 && x <= 114 && y <= 114), "固定的圓");
    const up0 = () => [...st.querySelectorAll(".dir")].every(d => { const r = deg(st.querySelector(".spikes")) + deg(d); return Math.abs((r % 360 + 540) % 360 - 180) < 1; }), a0 = deg(st.querySelector(".spikes")), g0 = deg(st.querySelector(".ring")); const ns = askPosted.filter(x => x.action === "askSize").length;
    await wait(900); const a1 = deg(st.querySelector(".spikes")), g1 = deg(st.querySelector(".ring")); ok(a1 < a0 && g1 > g0, "外圈順時針、刺反方向 " + [a0, a1, g0, g1]); ok(up0(), "字保持正的"); ok(askPosted.filter(x => x.action === "askSize").length === ns && JSON.stringify(JSON.parse(sized).shapes) === s0, "轉動不重報形狀");
    const bx = st.getBoundingClientRect(); ev(st, "pointermove", { clientX: bx.left + 105, clientY: bx.top + 57 }); await wait(400); ok(Math.abs(deg(st.querySelector(".spikes")) - 90) < 2 && up0(), "北指向游標 " + deg(st.querySelector(".spikes"))); ev(st, "pointerleave"); ok(spin === "slow", "離開回慢轉");
    ok(st.getAnimations({ subtree: true }).every(a => a.effect.getKeyframes().every(k => Object.keys(k).every(n => ["transform", "opacity", "offset", "computedOffset", "easing", "composite"].includes(n)))), "只動 transform");
    tap(st); ok(S().open, "按下不延後展開"); await wait(60); ok(spin === "off" && !anims.length, "展開就停"); await wait(560); tap(el("[data-later]")); ok(spin === "slow", "縮起又轉"); await wait(60);
    const pk = st.querySelector(".ring"); askTheme("dark"); ok(getComputedStyle(pk).color === "rgb(79, 195, 106)", "深色綠"); askTheme("light"); ok(getComputedStyle(pk).color === "rgb(215, 38, 27)", "淺色紅"); askTheme("dark"); }
  await fresh("短條", Q("s1", "A", { name: "甲", ask: "好嗎" })); if (S().open) tap(el("[data-later]")); await wait(60); ok(JSON.parse(sized).w === Math.ceil(el("#strip").getBoundingClientRect().width) && JSON.parse(sized).w < 300, "短的條不可有透明區 " + sized);
  up(Q("s1", "A", { name: "甲", ask: "好嗎" })); want = null; askRestore(false, ["s1|a:A"]); askGo(); ok(!S().open, "重新載入：看過的不彈"); askRestore(false, []); ok(posted("askWant").length > 0, "重新載入期間來的新題要彈"); askGo(); ok(S().open, "展開");
}
/* 蓋住檢查：提示那格跟每一顆會作答的按鈕都不重疊；每顆按鈕的四角與中心點到的就是它自己（看得到的部分） */
function uncovered(nm) {
  const o = el("#over").getBoundingClientRect(), card = el("#card").getBoundingClientRect();
  for (const b of document.querySelectorAll(".opt,[data-go],textarea")) {
    const r = b.getBoundingClientRect(); if (!r.width) continue;
    const top = Math.max(r.top, card.top), bot = Math.min(r.bottom, card.bottom); if (bot - top < 6) continue;          // 捲在外面的
    ok(bot <= o.top + 0.5, nm + " 提示疊到 " + (b.textContent || b.tagName).slice(0, 12));
    for (const [x, y] of [[r.left + 10, top + 3], [r.right - 10, top + 3], [r.left + 10, bot - 3], [r.right - 10, bot - 3], [(r.left + r.right) / 2, (top + bot) / 2]]) { const h = document.elementFromPoint(x, y); ok(h && (h === b || b.contains(h)), nm + " 點到別的 " + h?.className); }
  }
  ok(Math.round(o.height) === Math.round(parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--slot"))), nm + " 那格高度要固定 " + o.height);
}
const PM = id => ({ status: "需要你", sessionId: "p" + id, name: "權限", ask: "要不要讓它執行 Bash：" + "很長的指令 ".repeat(4), permit: { id, kind: "tool", tool: "Bash", summary: "rm -rf x" }, ago: 0 });
async function stacks() {
  await fresh("舊計時器", Q("s1", "A")); tap(opt(0)); await wait(3100); askResult("s1", "A", "沒有送出"); await wait(560); ok(S().visible.length === 1, "放回來"); await wait(5000); tap(opt(1)); ok(S().undo === "s1|a:A", "再答一次"); await wait(2500); ok(!S().visible.length, "第一次的 8 秒計時器不可把這題放回來");
  for (const [w, h] of [[440, 900], [240, 900], [240, 320], [440, 300]]) for (const last of [PM("P9"), Q("s9", "Z")]) {
    const nm = `${w}x${h} ${last.permit ? "權限框" : "題目"}`; await fresh(nm, Q("s1", "A"), Q("s2", "B"), Q("s3", "C"), last); askMax(w, h); await wait(560); uncovered(nm + " 0 條"); const hs = [];
    for (let i = 1; i <= 3; i++) { tap(opt(1)); await wait(560); ok(S().visible.length === 4 - i, nm + " 第 " + i + " 題有答到 " + S().visible.length); uncovered(nm + ` ${i} 條`); hs.push(Math.round(el("#over").getBoundingClientRect().height)); }
    ok(new Set(hs).size === 1, nm + " 1～3 條高度一樣 " + hs); const p = pos(), k = S().cur, ur = el("[data-undo]").getBoundingClientRect(), xy = [(ur.left + ur.right) / 2, (ur.top + ur.bottom) / 2];
    for (let t = 0; t < 40 && el("[data-undo]"); t++) { await wait(100); ok(pos() === p && S().cur === k, nm + " 收條時選項不可動 " + p + " → " + pos() + " " + S().cur); const at = document.elementFromPoint(...xy); ok(!at?.closest(".opt,[data-go]"), nm + " 復原鈕底下不可變成作答鈕 " + at?.className); if (at?.closest("button")) { } }
    const n0 = sends().length; tap(document.elementFromPoint(...xy)); ok(S().visible.length === 1 && S().undo !== k, nm + " 剛收掉點同一個地方不可作答 " + S().visible + " undo=" + S().undo); ok(n0 === 3, nm + " 三題都送了 " + n0); if (!S().open) tap(el("#strip"));
  }
  await fresh("條數一變就鎖", Q("s1", "A"), Q("s2", "B"), PM("P9")); askMax(440, 900); await wait(560); tap(opt(0)); await wait(700); tap(opt(0)); await wait(560); ok(!S().locked, "先沒鎖"); let locked = false;
  for (let t = 0; t < 60 && !locked; t++) { await wait(50); locked = S().locked; } ok(locked, "少一條要鎖"); tap(opt(2)); ok(S().visible.length === 1, "鎖住時點權限鈕不算"); await wait(4000);
}
/* 11-28 Keng「放行！全部」的對外單勾選卡：按選項只打勾、不送；按「確認放行」／Enter 才送 chosen；「全部不放」送空的 */
const PK = (sid, id) => Q(sid, id, { multi: true, ask: "「放行！全部」裡有 4 張對外的單，要你勾選確認。",
  options: ["BDEP2　組員a：firebase 部署，送到 Firebase 網站｜firebase deploy", "BLIN3　組員b：LINE 對外傳訊，送到 LINE｜line_send.py", "BGHP4　組員b：GitHub 公開發言，送到 GitHub｜gh pr create", "BPSH5　組員c：push 掃到密鑰，送到 GitHub｜Orbit42"] });
async function picks() {
  await fresh("勾選：按選項只打勾", PK("s1", "P"));
  ok(el(".pick") && el(".pick").style.display !== "none" && el(".free").style.display === "none", "勾選題要有確認列、沒有補充框");
  ok(el("[data-confirm]").disabled, "沒勾時確認鈕不能按"); tap(el("[data-confirm]")); ok(!S().undo, "沒勾按確認不送");
  tap(opt(0)); tap(opt(2)); ok(!S().undo && S().visible.length === 1, "點選項不可送出 " + S().undo);
  ok(opt(0).classList.contains("on") && opt(2).classList.contains("on") && !opt(1).classList.contains("on"), "點到的要打勾");
  ok(el(".pick .what").textContent.includes("已勾 2 張：BDEP2、BGHP4"), "送出前看得到勾了哪幾張 " + el(".pick .what").textContent);
  tap(opt(2)); ok(!opt(2).classList.contains("on") && el(".pick .what").textContent.includes("已勾 1 張：BDEP2"), "再點一次取消");
  tap(el("#card")); key("3"); key("4"); key("4"); ok(!S().undo && opt(2).classList.contains("on") && !opt(3).classList.contains("on"), "數字鍵也只是切換勾選");
  ok(el("[data-confirm]").textContent === "確認放行 2 張", "確認鈕寫張數 " + el("[data-confirm]").textContent);
  await wait(3200); ok(!sends().length, "勾了等再久也不會自己送");
  key("Enter"); ok(S().undo === "s1|a:P", "Enter＝確認放行"); ok(!sends().length, "3 秒內還沒真的送");
  await wait(3100); const s = sends()[0];
  ok(sends().length === 1 && JSON.stringify(s.chosen) === "[0,2]" && s.askId === "P" && s.option === undefined && s.free === undefined, "只送勾的第幾個 " + JSON.stringify(sends()));
  await fresh("勾選：復原後勾選還在", PK("s1", "P")); tap(opt(1)); tap(el("[data-confirm]")); ok(S().undo === "s1|a:P", "按確認"); tap(el("[data-undo]")); ok(!S().undo, "復原"); await wait(600);
  ok(opt(1).classList.contains("on"), "復原後勾選還在"); await wait(3200); ok(!sends().length, "復原後不送");
  await fresh("勾選：全部不放", PK("s1", "P")); tap(opt(0)); tap(el("[data-none]")); ok(S().undo === "s1|a:P", "全部不放也走 3 秒復原"); await wait(3100);
  ok(sends().length === 1 && JSON.stringify(sends()[0].chosen) === "[]", "全部不放送空的 " + JSON.stringify(sends()));
  await fresh("勾選：題目換了勾選作廢", PK("s1", "P")); tap(opt(0)); up({ ...PK("s1", "P"), options: ["BXXXX　別的單", "BYYYY　別的單"] }); await wait(600);
  ok(!opt(0).classList.contains("on") && el("[data-confirm]").disabled, "選項變了勾選要清掉");
}
/* 11-30 T1130034649 Keng：從左下角羅盤點開，不點卡片就能用 ← → ↑ ↓、數字、Enter；自動展開不搶；收起焦點還回去；補充框方向鍵照常 */
async function roseKeys() {
  askMax(440, 900); askRestore(true);
  const padAt = () => [...document.querySelectorAll(".opt")].findIndex(b => b.classList.contains("pad"));
  await fresh("羅盤點開直接用鍵盤", Q("s1", "A", { options: ["甲", "乙（建議）", "丙", "丁"] }), Q("s2", "B"), Q("s3", "C"));
  if (S().open) { await wait(560); tap(el("[data-later]")); } ok(!S().open && !S().armed, "先縮成羅盤"); askPosted.length = 0;
  tap(el("#strip")); ok(S().open && S().armed, "點羅盤展開就收鍵盤（不用再點卡片）"); ok(posted("askKey").length === 1, "跟原生端要焦點一次 " + posted("askKey").length);
  key("ArrowRight"); ok(S().cur === "s2|a:B", "不點卡片直接按 → 切題 " + S().cur);
  key("ArrowLeft"); ok(S().cur === "s1|a:A", "← 回第 1 題");
  key("ArrowDown"); ok(padAt() === 2, "不點卡片直接按 ↓ 移選取（從建議往下） " + padAt()); key("ArrowUp"); key("ArrowUp"); ok(padAt() === 0, "↑ 往上");
  const tx = el("textarea"); press(tx); tx.focus(); tx.value = "abc"; tx.setSelectionRange(3, 3);
  key("ArrowLeft", {}, tx); key("ArrowRight", {}, tx); key("ArrowDown", {}, tx); key("ArrowUp", {}, tx); ok(S().cur === "s1|a:A" && padAt() === 0, "補充說明框裡方向鍵不切題、不動選取"); key("1", {}, tx); ok(!S().undo, "補充框裡的數字是字"); tx.blur(); tx.value = ""; ev(tx, "input");
  await wait(560); key("Enter"); ok(S().undo === "s1|a:A", "Enter 送目前選的"); await wait(3100); ok(sends().length === 1 && sends()[0].option === "甲", "送出「甲」 " + JSON.stringify(sends().map(x => x.option)));
  await fresh("羅盤點開數字鍵", Q("s1", "A"), Q("s2", "B")); if (S().open) { await wait(560); tap(el("[data-later]")); } tap(el("#strip")); await wait(560); key("2"); ok(S().undo && sends().length === 0, "點開後直接按 2 作答（照舊 3 秒可復原）"); await wait(3100); ok(sends().length === 1 && sends()[0].option === "先不要", "送出第 2 個 " + JSON.stringify(sends().map(x => x.option)));
  await fresh("羅盤點開後 Esc 收起還焦點", Q("s1", "A")); if (S().open) { await wait(560); tap(el("[data-later]")); } askPosted.length = 0; tap(el("#strip")); ok(S().armed, "收鍵盤");
  key("Escape"); ok(!S().open && !S().armed && document.body.classList.contains("mini"), "Esc 縮回羅盤"); ok(posted("askFocusBack").length === 1, "收起要把焦點還給原本的視窗"); key("1"); key("ArrowRight"); ok(!S().undo && !S().open, "收起後按鍵不作答");
  await fresh("稍後再答也還焦點", Q("s1", "A")); if (!S().open) tap(el("#strip")); await wait(560); askPosted.length = 0; tap(el("[data-later]")); ok(posted("askFocusBack").length === 1 && !posted("askKey").length, "稍後再答＝收起並還焦點");
  await fresh("跳走不還焦點", Q("s1", "A")); if (!S().open) tap(el("#strip")); await wait(560); askPosted.length = 0; tap(el(".top .nm")); ok(posted("focus").length === 1 && !posted("askFocusBack").length, "跳到終端機由 focus 接手，不另外還");
  // 使用中（10 秒內打字／捲動）由原生端擋著不叫 askGo（AskFloatTests 驗）；這裡驗：還沒 askGo 前只閃不收鍵，askGo（＝沒在用）展開就直接收鍵
  await fresh("自動展開", Q("s1", "A")); if (!S().open) askGo(); if (S().open) { await wait(560); tap(el("[data-later]")); } want = null; askPosted.length = 0;
  up(Q("s1", "A"), Q("s2", "B"), Q("s3", "C")); ok(posted("askWant").length === 1 && !S().open && !S().armed, "使用中：新題先排著、只閃不跳不收鍵");
  key("ArrowRight"); key("ArrowDown"); key("1"); ok(!S().open && !S().undo && !posted("askKey").length, "排著的時候按鍵照舊留給終端機");
  askGo(); ok(S().open && S().cur === "s3|a:C" && S().armed && posted("askKey").length === 1, "停手後自動展開：直接收鍵盤、跟原生端要焦點");
  key("ArrowLeft"); ok(S().cur === "s2|a:B", "自動展開後不點卡片直接 ← 切題"); key("ArrowDown"); ok(padAt() === 1, "↓ 移選取 " + padAt());
  await wait(560); key("1"); ok(S().undo === "s2|a:B", "數字鍵直接作答"); await wait(3100); ok(sends().length === 1 && sends()[0].askId === "B", "送出 B " + JSON.stringify(sends().map(x => x.askId)));
  await wait(560); tap(el("[data-later]")); ok(!S().open && posted("askFocusBack").length === 1, "收起焦點還回原視窗");
  askPosted.length = 0; askShow("s1"); ok(S().open && !S().armed && !posted("askKey").length, "戰情列叫出不搶");
  await wait(560); tap(el("[data-later]")); askPosted.length = 0; ev(el("#strip"), "pointerdown", { screenX: 10, screenY: 10 }); ev(document, "pointermove", { screenX: 60, screenY: 40 }); ev(el("#strip"), "pointerup"); ev(el("#strip"), "click");
  ok(!S().open && !posted("askKey").length, "拖羅盤不算點開、不要焦點");
}
/* 11-30 T1130043159 Keng「答完一題後也要能直接用鍵盤答下一題」 */
async function nextKeys() {
  askMax(440, 900); askRestore(true);
  const padAt = () => [...document.querySelectorAll(".opt")].findIndex(b => b.classList.contains("pad"));
  await fresh("鍵盤答完接下一題", Q("s1", "A"), Q("s2", "B", { options: ["甲", "乙（建議）", "丙", "丁"] }), Q("s3", "C"));
  tap(el("#card .tag")); await wait(560); key("1"); ok(S().undo === "s1|a:A" && S().cur === "s2|a:B", "答 A 停在 B");
  ok(S().armed, "還有下一題：鍵盤留著"); ok(!posted("askFocusBack").length, "不還焦點"); ok(padAt() === -1, "選取回到建議");
  key("ArrowDown"); ok(padAt() === 2, "不點擊直接 ↓ 作用在 B " + padAt()); key("ArrowUp"); ok(padAt() === 1, "↑");
  key("Enter"); ok(S().undo === "s1|a:A" && S().cur === "s2|a:B", "0.5 秒內 Enter 不連答");
  key("2"); ok(S().cur === "s2|a:B", "0.5 秒內數字鍵也不算");
  key("ArrowRight"); ok(S().cur === "s3|a:C", "不點擊直接 → 作用（方向鍵不鎖）"); key("ArrowLeft"); ok(S().cur === "s2|a:B", "←");
  await wait(560); key("2"); ok(S().undo === "s2|a:B" && S().cur === "s3|a:C", "不點擊直接按 2 答 B"); ok(S().armed, "還有 C：照留鍵盤");
  await wait(560); key("Enter"); ok(S().undo === "s3|a:C" && !S().visible.length, "Enter 答最後一題 C"); ok(!S().armed, "沒有下一題了：解除"); ok(posted("askFocusBack").length === 1, "最後一題鍵盤答完焦點立刻回原視窗（不等 3 秒，T1130052515）"); ok(!!el("[data-undo]"), "3 秒復原照舊在"); ok(JSON.parse(sized).mode !== "hidden", "卡片照舊倒數後才收");
  key("Enter"); key("1"); await wait(3300); ok(sends().map(x => x.askId + ":" + x.option).join() === "A:好，照做,B:乙,C:好，照做", "各一次、沒有連答 " + sends().map(x => x.askId + ":" + x.option));
  up(); await wait(1700); ok(JSON.parse(sized).mode === "hidden", "最後一題答完卡片收掉"); ok(posted("askFocusBack").length >= 1, "收掉後焦點還給原視窗");
  await fresh("滑鼠答完接著鍵盤", Q("s1", "A"), Q("s2", "B")); await wait(560); tap(opt(0)); ok(S().cur === "s2|a:B" && S().armed && !posted("askFocusBack").length, "滑鼠答 A 後鍵盤留在 B");
  key("ArrowDown"); ok(padAt() === 1, "直接 ↓"); await wait(560); key("2"); ok(S().undo === "s2|a:B", "直接按 2 答 B"); await wait(3100);
  await fresh("滑鼠答最後一題還焦點", Q("s1", "A")); await wait(560); tap(opt(0)); ok(posted("askFocusBack").length === 1 && !S().armed, "滑鼠答完沒下一題：馬上還焦點"); await wait(3100);
  await fresh("補充框送出後", Q("s1", "A"), Q("s2", "B")); const t = el("textarea"); press(t); t.focus(); t.value = "x"; ev(t, "input"); key("Enter", { metaKey: true }, t); ok(S().cur === "s2|a:B" && S().armed && document.activeElement !== el("textarea"), "⌘Enter 送出後停在 B、鍵盤留著、不在輸入框裡");
  const t2 = el("textarea"); press(t2); t2.focus(); t2.value = "ab"; t2.setSelectionRange(2, 2); key("ArrowLeft", {}, t2); key("ArrowDown", {}, t2); ok(S().cur === "s2|a:B" && padAt() === -1, "補充框裡方向鍵照常"); t2.blur(); t2.value = ""; ev(t2, "input"); await wait(3100);
}
/* Gavin5 複核（T1125041307）的反例 */
const pos = () => [...document.querySelectorAll(".opt")].map(o => { const r = o.getBoundingClientRect(), v = JSON.parse(sized); return [r.left, r.top - v.h, r.width, r.height].map(Math.round).join(); }).join(" ");      // 卡片貼右下：對視窗下緣的位置
async function reviews() {
  askMax(440, 900); await wait(560);
  await fresh("復原條不位移", Q("s1", "A"), Q("s2", "B"), Q("s3", "C")); await wait(100); const q1 = [Q("s2", "B"), Q("s3", "C")];
  tap(opt(0)); await wait(600); const p0 = pos(); ok(el("#over [data-undo]"), "有復原條"); await wait(2700); ok(!el("#over [data-undo]"), "復原條收掉"); ok(pos() === p0, "復原條收掉選項不可移動 " + p0 + " → " + pos()); up(...q1); await wait(100); ok(pos() === p0, "題目拿掉後也不移動");
  await fresh("提示不位移", Q("s1", "A")); const p1 = pos(); askResult("s1", "A", "「x」這題已經答過或已收掉，沒有送出"); await wait(60); ok(el("#over .st") && pos() === p1, "提示出現不可移動 " + p1 + " → " + pos()); await wait(4200); ok(pos() === p1, "提示收掉不可移動");
  up(Q("s1", "A", { askState: "sending" })); await wait(60); ok(pos() === p1, "狀態列出現不可移動");
  await fresh("版面一動就鎖", Q("s1", "A")); ok(!S().locked, "先沒鎖"); askMoved(); ok(S().locked, "原生端移了位置"); tap(opt(0)); ok(!S().undo, "位移後 0.5 秒內不算"); press(opt(0)); await wait(560); release(opt(0)); ok(!S().undo, "按下那刻還在鎖，放開也不算"); askMax(300, 900); tap(opt(0)); ok(!S().undo, "寬度變了也鎖"); await wait(560); press(opt(0)); askMoved(); release(opt(0)); ok(!S().undo, "按著的時候位移，放開不算"); await wait(560); tap(opt(0)); ok(S().undo === "s1|a:A", "過了就能按"); askMax(440, 900);
  await fresh("復原後要再點卡片", Q("s1", "A"), Q("s2", "B")); tap(opt(0)); await wait(600); tap(el("#card .sum").parentNode); ok(S().armed, "點過 B"); tap(el("[data-undo]")); ok(S().cur === "s1|a:A" && !S().armed, "復原就解除"); await wait(600); key("2"); key("Enter"); ok(!S().undo, "沒點過 A 的卡不作答"); tap(el("#card .sum").parentNode); key("2"); ok(S().undo === "s1|a:A", "點過才算");
  await fresh("凍結", Q("s1", "A")); tap(opt(0)); const until = Date.now() + 6000; while (Date.now() < until); await wait(80); ok(!sends().length && S().visible.length === 1 && (el("#over")?.textContent || "").includes("停住太久"), "凍結 6 秒醒來不送、放回 " + el("#over").textContent); key("1"); ok(!S().undo, "醒來不收鍵盤");
  await fresh("各自倒數", Q("s1", "A"), Q("s2", "B"), Q("s3", "C")); tap(opt(0)); await wait(700); tap(opt(1)); ok(el("#over").textContent.includes("2 題待送") && document.querySelectorAll("#over [data-undo]").length === 1, "合成一條 " + el("#over").textContent); ok(!sends().length, "第一題沒提早"); tap(el('[data-undo="s2|a:B"]')); ok(el('[data-undo="s1|a:A"]'), "復原最新那題後換上一題"); await wait(3200); ok(sends().map(x => x.askId + x.option).join() === "A好，照做", "只復原那題，另一題照送 " + sends().map(x => x.askId));
  await fresh("草稿回來", Q("s1", "A")); const t = el("textarea"); t.value = "草稿"; ev(t, "input"); up(); await wait(1700); up(); up(Q("s1", "A")); await wait(50); ok(el("textarea").value === "草稿", "同一題回來草稿要在");
  await fresh("可以再按的說法", Q("s1", "A")); tap(opt(0)); await wait(3100); up(Q("s1", "A")); await wait(8200); ok(el("#over").textContent.includes("可以再按"), "claim 會收才說可以再按 " + el("#over").textContent); up(Q("s1", "A", { askState: "sending" })); ok(!el("#over").textContent.includes("可以再按") && el("#over").textContent.includes("正在送"), "送出中不可說可以再按"); up(Q("s1", "A", { askState: "unsure" })); ok(!el("#over").textContent.includes("可以再按"), "沒確認到也不可說");
  await fresh("重新載入恢復", Q("s1", "A")); askRestore(false); ok(document.body.classList.contains("mini"), "縮成一條要留著"); askRestore(true); ok(S().open, "展開也要留著"); await wait(560); tap(el("[data-later]")); ok(posted("askOpen").at(-1)?.open === false, "有告訴原生端"); askRestore(true);
  await fresh("標題兩行", Q("s1", "A", { name: "開發 · Orbit42", doing: "答案卡補修" }), Q("s2", "B", { name: "開發 · Orbit42", doing: "終端機浮起".repeat(12) })); ok(el(".top .nm").textContent === "開發 · Orbit42 · 答案卡補修", "要帶工作標題 " + el(".top .nm").textContent);
  tap(el('[data-nav="1"]')); const nm = el(".top .nm"); ok(nm.textContent.endsWith("終端機浮起") && nm.scrollWidth <= nm.clientWidth + 1 && el("#card").scrollWidth <= el("#card").clientWidth, "同職責同專案分得出來、展開整段看得到"); await wait(560); tap(el("[data-later]")); ok(el("#strip").title.includes("終端機浮起") && el("#strip").getBoundingClientRect().width === 114, "扇形提示寫全名"); tap(el("#strip")); ok(S().open, "點開看全"); await wait(560);
  up(Q("s1", "A", { name: "甲", doing: "甲" })); await wait(1700); ok(el(".top .nm").textContent === "甲", "一樣的不重複");
  await fresh("不可注入", Q("s1", "<img src=x onerror=window.xss=1>", { options: ["<img src=x onerror=window.xss=1>", "b"], name: "<b onmouseover=1>", ask: "<script>window.xss=1<\/script>" })); await wait(300); ok(window.xss === undefined && !el("#card img"), "字就是字");
}
async function shot() {
  askTheme(P.get("theme")); document.body.style.padding = "0"; askMax(+(P.get("w") || 440), 900);
  const long = { name: "Orbit42 開發 · Orbit42", summary: "答案卡移到最上層、點標題會跳過去、失焦就不收鍵盤", ask: "答案卡做了 4 件事：浮在所有終端機上面、點標題跳到那顆、縮成一條不擋輸入框、送出後 3 秒內可以復原。要裝進 Orbit42 並重開嗎？（重開會打斷你正在用的畫面）", options: ["好，跟 Hana5 那批一起裝，裝之前再問我一次（建議）", "先不要，我想看過深色和淺色兩版的放大圖再決定要不要裝", "只推到分支", "先停著，等終端機滑過浮起也做完再一起裝"] };
  const qs = { short: [Q("s1", "A", { name: "秘書 · Orbit42", ask: "要 push 嗎？", options: ["好，push（建議）", "先不要", "等我看過", "改天"] })], long: [Q("s1", "A", long)], three: [Q("s1", "A", { name: "秘書 · Orbit42", ask: "要 push 嗎？" }), Q("s2", "B"), Q("s3", "C")], unsure: [Q("s1", "A", { ...long, askState: "unsure" })] }[CASE.split("-")[0]];
  up(...qs); if (CASE.endsWith("strip")) collapse(false); if (CASE.endsWith("undo")) { await wait(560); tap(opt(0)); }
}
addEventListener("load", async () => {
  try { if (CASE === "check") await Promise.race([checks(), wait(440000).then(() => fails.push("跑太久，停在 " + name))]); else await shot(); } catch (e) { fails.push(name + " 例外 " + e.stack); }
  if (CASE === "check") fetch("/result", { method: "POST", body: JSON.stringify({ n, fails }) });
});
"""
tmp = tempfile.mkdtemp(prefix="askfloat-")
s = open(WEB + "/ask.html", encoding="utf-8").read()
assert "Content-Security-Policy" in s
s = re.sub(r'<meta http-equiv="Content-Security-Policy"[^>]*>', "", s)      # 測試頁要把結果送回來
open(tmp + "/ask.html", "w", encoding="utf-8").write(s + "<script>" + JS + "</script>")
got, done = [], threading.Event()


class H(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *x): pass

    def do_POST(self):
        got.append(self.rfile.read(int(self.headers["Content-Length"])).decode()); done.set(); self.send_response(204); self.end_headers()


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(H, directory=tmp)); threading.Thread(target=srv.serve_forever, daemon=True).start()
URL = f"http://127.0.0.1:{srv.server_port}/ask.html?"
BASE = [CHROME, "--headless=new", "--no-first-run", "--hide-scrollbars"]
p = subprocess.Popen(BASE + ["--remote-debugging-port=0", f"--user-data-dir={tmp}/r", "--window-size=700,1000", URL + "case=check"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
done.wait(460); p.terminate(); p.wait(20)
r = json.loads(got[0]) if got else {"n": 0, "fails": ["沒有結果（頁面沒跑完）"]}
print(f"答案卡浮層：{r['n']} 項，失敗 {len(r['fails'])}")
for x in r["fails"]: print("   ✗", x)
if a.shots:
    os.makedirs(a.shots, exist_ok=True)
    for th in ("dark", "light"):
        for c, w in (("short", 440), ("long", 440), ("long-narrow", 240), ("three", 440), ("short-strip", 440), ("three-strip", 440), ("three-undo", 440), ("unsure", 440), ("long", 560), ("long", 300)):
            subprocess.run(BASE + [f"--user-data-dir={tmp}/s", "--window-size=600,760", "--force-device-scale-factor=2", "--virtual-time-budget=1500", "--default-background-color=" + ("303034ff" if th == "dark" else "d8d8d8ff"),
                                   f"--screenshot={a.shots}/{th}-{c}-{w}.png", URL + f"case={c}&theme={th}&w={w}"], capture_output=True, timeout=60)
srv.shutdown(); shutil.rmtree(tmp, ignore_errors=True)
sys.exit(1 if r["fails"] or not r["n"] else 0)
