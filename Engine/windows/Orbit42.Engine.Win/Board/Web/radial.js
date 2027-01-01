// 衛星右鍵的徑向選單（2027-01 Keng；動態參考 uixalaminhasan 的 IG 作品，選項照他 45 天實際下的指令排）
// sphere.html 在網址帶 radial=1（Mac 的 Orbit42）時用它；Windows／手機沒帶 ⇒ 照舊送 cardMenu 開原生選單。
//   Radial.open({ sid, name, status, doing, progress, captain, moons, x, y, px, py }, post)   x,y＝衛星位置；px,py＝滑鼠按下的位置
//   Radial.facts({ sid, busy, git, files, report, folder })   原生端查好後回來（忙不忙、幾個檔還沒推、有沒有報告）
//   選了 ⇒ post({ action:"satAct", sessionId, act, sub, text })；開／收 ⇒ post({ action:"orbit", cmd:"radial:x,y,w,h"／"radial:" })（蓋到的終端機視窗讓開）
// 尺寸：長度都是 4 的倍數；角度 15 度一格（一圈 24 格）。中文字一律直立。
(() => {
  "use strict";
  const NS = "http://www.w3.org/2000/svg", RAD = Math.PI / 180;
  const CSS = `
  #rdl { position: fixed; inset: 0; z-index: 40; pointer-events: none; font: 13px/1.4 -apple-system, "PingFang TC", sans-serif; -webkit-user-select: none; user-select: none;
    --r-seg: #1d1d1f; --r-hub: #111112; --r-line: rgba(255,255,255,.14); --r-ink: #4fc36a; --r-dim: rgba(242,242,242,.66); --r-text: #f2f2f2; --b0: #454c58; --b1: #1f242b; --b2: #323843; --tick: #39c6ff;
    --c1: #ff6a1a; --c2: #ffb52e; --c3: #37c8ff; --c4: #2b5bff; }
  :root[data-theme="light"] #rdl { --r-seg: #e3e6ee; --r-hub: #fff; --r-line: rgba(0,0,0,.14); --r-ink: #141414; --r-dim: rgba(20,20,20,.7); --r-text: #141414; --b0: #2b3038; --b1: #0c0e11; --b2: #1b1f25; --tick: #0a86ad; }
  #rdl.on { pointer-events: auto; }
  #rdl .veil { position: absolute; inset: 0; background: var(--bg, #0b0b0c); opacity: 0; transition: opacity .2s; } #rdl.on .veil { opacity: .86; }
  #rdl .lead { position: absolute; inset: 0; width: 100%; height: 100%; } #rdl .lead line { stroke: var(--tick); stroke-width: 2; stroke-dasharray: 0 6; stroke-linecap: round; } #rdl .lead circle { fill: none; stroke: var(--tick); stroke-width: 2; }
  #rdl .dial { position: absolute; left: 0; top: 0; width: 0; height: 0; visibility: hidden; transition: visibility 0s .2s; } #rdl.dialOn .dial { visibility: visible; transition: none; }
  #rdl .din { scale: .72; opacity: 0; transition: scale .2s cubic-bezier(.4,0,.6,1), opacity .18s; } #rdl.dialOn .din { scale: 1; opacity: 1; transition: scale .24s cubic-bezier(.2,.8,.3,1), opacity .12s; }
  #rdl .din > svg { position: absolute; left: -250px; top: -250px; width: 500px; height: 500px; overflow: visible; }
  #rdl .seg path { stroke-linejoin: round; } #rdl .f { fill: var(--r-seg); stroke: var(--r-seg); } #rdl .b { fill: url(#rdlBody); stroke: url(#rdlBody); }
  #rdl .g, #rdl .h { fill: none; stroke: url(#rdlHalo); }
  #rdl .seg text { fill: var(--r-ink); font-weight: 600; text-anchor: middle; transition: fill .12s; } #rdl .seg.sel text { fill: #fff; }
  #rdl .ic { fill: none; stroke: var(--r-ink); stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; transition: stroke .12s; } #rdl .seg.sel .ic { stroke: #fff; }
  #rdl .seg.off .lab { opacity: .4; } #rdl .tick { stroke: var(--r-text); stroke-linecap: round; } #rdl .tick.hot { stroke: var(--tick); }
  #rdl .hub { position: absolute; left: -72px; top: -72px; width: 144px; height: 144px; border-radius: 50%; background: var(--r-hub); box-shadow: 0 0 0 1px var(--r-line), 0 2px 12px rgba(0,0,0,.1); overflow: hidden; text-align: center; }
  #rdl .hub div { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; transform-origin: 50% 300px; animation: rdlIn .3s cubic-bezier(.2,.8,.3,1) both; }
  #rdl .hub div.out { animation: rdlOut .3s cubic-bezier(.2,.8,.3,1) both; }
  @keyframes rdlIn { from { rotate: calc(var(--d) * 34deg); } } @keyframes rdlOut { to { rotate: calc(var(--d) * -34deg); } }
  #rdl .hub b { font-size: 36px; line-height: 40px; font-weight: 700; color: var(--r-ink); font-variant-numeric: tabular-nums; } #rdl .hub b.w { font-size: 24px; line-height: 32px; }
  #rdl .hub span { max-width: 120px; font-size: var(--small, 12px); line-height: 1.35; color: var(--r-dim); white-space: pre-line; }
  #rdl .hint { position: absolute; left: 50%; bottom: 16px; transform: translateX(-50%); width: max-content; max-width: calc(100% - 32px); padding: 4px 12px; border-radius: 16px; background: var(--r-hub); font-size: 14px; line-height: 20px; color: var(--r-text); opacity: 0; transition: opacity .16s; } #rdl.dialOn .hint { opacity: 1; }
  #rdl .halo { background: conic-gradient(var(--c1), var(--c2), var(--c3), var(--c4), var(--c3), var(--c1)); }
  #rdl .ring { position: absolute; left: -16px; top: -16px; width: 32px; height: 32px; border-radius: 50%; opacity: 0; transition: opacity .12s; -webkit-mask: radial-gradient(circle, #0000 11px, #000 12px, #000 14px, #0000 16px); mask: radial-gradient(circle, #0000 11px, #000 12px, #000 14px, #0000 16px); } #rdl .ring.on { opacity: 1; }
  #rdl .pill { position: absolute; left: 0; top: 0; display: flex; align-items: center; gap: 8px; height: 48px; padding: 0 12px 0 8px; border-radius: 24px; background: linear-gradient(160deg, var(--b0), var(--b1) 60%); color: #fff; font-size: 14px; font-weight: 600; white-space: nowrap; visibility: hidden; }
  #rdl .pill i { width: 32px; height: 32px; border-radius: 50%; display: grid; place-items: center; animation: rdlTurn 3s linear infinite; } #rdl .pill i::before { content: ""; width: 26px; height: 26px; border-radius: 50%; background: var(--b1); }
  #rdl .pill svg { position: absolute; left: 13px; width: 22px; height: 22px; fill: none; stroke: #fff; stroke-width: 1.8; stroke-linecap: round; stroke-linejoin: round; }
  #rdl .pill em { max-width: 200px; overflow: hidden; text-overflow: ellipsis; font: 600 12px/24px -apple-system, "PingFang TC", sans-serif; padding: 0 8px; border-radius: 12px; background: rgba(255,255,255,.16); }
  #rdl .pill::after { content: ""; position: absolute; inset: 0; border-radius: inherit; border: 2px solid var(--tick); opacity: 0; }
  #rdl .pill.on { visibility: visible; animation: rdlPill 2.2s both; } #rdl .pill.on::after { animation: rdlWave .6s .08s cubic-bezier(.2,.8,.3,1) both; }
  @keyframes rdlTurn { to { rotate: 360deg; } } @keyframes rdlPill { 0% { opacity: 0; scale: .8; } 9%, 90% { opacity: 1; scale: 1; } 100% { opacity: 0; scale: 1; visibility: hidden; } } @keyframes rdlWave { from { inset: 0; opacity: .8; } to { inset: -24px; border-radius: 48px; opacity: 0; } }
  #rdl .say { position: absolute; display: none; width: 360px; max-width: calc(100% - 32px); padding: 16px; border-radius: 16px; background: var(--r-hub); border: 1px solid var(--r-line); color: var(--r-text); } #rdl.sayOn .say { display: block; }
  #rdl .say b { display: block; margin-bottom: 8px; font-size: 14px; } #rdl .say textarea { display: block; width: 100%; height: 72px; resize: none; padding: 8px; border: 1px solid var(--r-line); border-radius: 8px; background: transparent; color: var(--r-text); font: 14px/20px -apple-system, "PingFang TC", sans-serif; outline: none; -webkit-user-select: text; user-select: text; } #rdl .say textarea:focus { border-color: var(--tick); }
  #rdl .say p { display: flex; align-items: center; justify-content: space-between; gap: 8px; margin: 12px 0 0; color: var(--r-dim); } #rdl .say button { height: 28px; padding: 0 16px; border: 0; border-radius: 14px; background: linear-gradient(160deg, var(--b0), var(--b1)); color: #fff; font-weight: 600; }
  @media (prefers-reduced-motion: reduce) { #rdl *, #rdl *::after { transition: none !important; } #rdl .hub div, #rdl .pill i, #rdl .pill.on::after { animation: none !important; } #rdl .din { scale: 1 !important; } }`;

  // ── 六個動作（位置固定，不能用的變灰）。s＝這顆衛星；big／d＝選到時中央的字；ask＝拖放選到時多問一次 ──
  const moon = (s, k) => s.moons.find(m => m.kind === k), short = (t, n = 10) => { t = String(t || ""); return t.length > n ? t.slice(0, n) + "⋯" : t; };
  const results = s => [s.report && { id: "report", k: "報告", big: "報告", d: short(s.report, 16) }, moon(s, "3d") && { id: "3d", k: "3D", big: "3D", d: short(moon(s, "3d").title, 16) || "最近的檔" }, moon(s, "web") && { id: "web", k: "網頁", big: "網頁", d: short(moon(s, "web").title, 16) || "最近的頁面" }].filter(Boolean);
  const ACTS = [
    { id: "say", k: "說一句話", big: () => "說吧", d: () => "打字交代它", ic: "M4 5h14v10H10l-4 4v-4H4z" },
    { id: "open", k: "打開成果", t: "看成果", big: s => results(s).length || "資料夾", d: s => results(s).length ? "樣成果可以看" : "還沒有成果\n先看專案資料夾", ic: "M4 7h5l2 2h7v9H4zM4 7v11",
      off: s => !results(s).length && s.folder === false && "還沒有成果", sub: s => [...results(s), ...(s.folder === false ? [] : [{ id: "folder", k: "資料夾", big: "資料夾", d: "在 Finder 打開" }])] },
    { id: "continue", k: "繼續做", big: s => s.progress > 0 && s.progress < 100 ? s.progress + "%" : "接著做", d: s => s.progress > 0 && s.progress < 100 ? "從這裡接著做" : "剛剛的下一步", ic: "M7 5l11 6-11 6z", off: s => s.busy && "它已經在做了" },
    { id: "stop", k: "停下來", big: () => "停一下", d: () => "內容都會留著", ic: "M6 6h10v10H6z", off: s => !s.busy && "它沒有在跑" },
    { id: "wrap", k: "收工", big: () => "收工", d: s => s.files ? `${s.files} 個檔先推再關` : "存好再關閉", ic: "M11 4v7M6.5 6.5a7 7 0 109 0", ask: true, off: s => s.captain ? "秘書要用換哨" : s.busy && "它還在做事\n先停下來", sub: () => [
      { id: "close", k: "先推送再關閉", l: ["先推送", "再關閉"], big: "推送", d: "推上 GitHub\n再關掉視窗", ask: true }, { id: "clear", k: "直接清空", l: ["直接", "清空"], big: "清空", d: "對話清掉\n視窗留著", ask: true },
      { id: "handover", k: "先交接再清空", l: ["先交接", "再清空"], big: "交接", d: "寫好交接檔\n再清掉對話", ask: true }] },
    { id: "push", k: "推上 GitHub", t: "推上去", big: s => s.files, d: () => "個檔還沒推", ic: "M11 17V5M6 10l5-5 5 5M4 19h14", ask: true, off: s => s.git == null ? "正在看有沒有\n東西要推" : !s.git ? "這裡不是\nGit 專案" : !s.files && "都推上去了" },
  ];

  const IN = 84, IDLE = 148, R2 = 172, R3 = 224, M = 248, GAP = 8, CORNER = 12, CORNER2 = 8, N = ACTS.length, NOM = 360 / N, SUBW = 30, SAFE = 16;
  const FISH = [{ w: 90, r: 164 }, { w: 75, r: 156 }, { w: 45, r: 136 }, { w: 30, r: 124 }];      // 離選中那格 0～3 格遠：6、5、3、2 格寬
  const $ = c => root.querySelector(c), el = (n, a = {}, p) => { const e = document.createElementNS(NS, n); for (const k in a) e.setAttribute(k, a[k]); p?.append(e); return e; };
  const still = matchMedia("(prefers-reduced-motion: reduce)");
  const norm = d => ((d + 180) % 360 + 360) % 360 - 180, lerp = (a, b, t) => a + (b - a) * t, at = (r, d) => [r * Math.sin(d * RAD), -r * Math.cos(d * RAD)], p2 = (r, d) => at(r, d).map(v => v.toFixed(2)).join(" ");
  function sector(a0, a1, r0, r1, cr) {      // 描邊當圓角 ⇒ 幾何內縮 cr；兩格之間固定留 GAP
    const g = GAP / 2 + cr, i = r0 + cr, o = Math.max(i + 1, r1 - cr), m = (a0 + a1) / 2, gi = Math.asin(g / i) / RAD, go = Math.asin(g / o) / RAD;
    const i0 = Math.min(a0 + gi, m), i1 = Math.max(a1 - gi, m), o0 = Math.min(a0 + go, m), o1 = Math.max(a1 - go, m);
    return `M${p2(i, i0)}L${p2(o, o0)}A${o} ${o} 0 0 1 ${p2(o, o1)}L${p2(i, i1)}A${i} ${i} 0 0 0 ${p2(i, i0)}Z`;
  }
  const spring = (v, to = v) => [v, 0, to];      // [現在, 速度, 目標]：約 0.25 秒到位、幾乎不晃
  function tick(s, dt) { if (still.matches) { s[0] = s[2]; s[1] = 0; return; } for (let i = 0; i < 2; i++) { const h = dt / 2; s[1] += ((s[2] - s[0]) * 420 - s[1] * 34) * h; s[0] += s[1] * h; } }

  let root, ticks, cur = null, send = () => {}, segs = [], subs = [], sel = -1, sub = -1, C = { x: 0, y: 0, k: 1 }, down = null, armed = false, ang = null, raf = 0, lastT = 0, pt = null, outS = spring(0), outC = 0, outW = 0, hubKey = "";
  function build() {
    if (root) return;
    document.head.append(Object.assign(document.createElement("style"), { textContent: CSS }));
    root = document.createElement("div"); root.id = "rdl";
    root.innerHTML = `<div class="veil"></div><svg class="lead" aria-hidden="true"></svg><div class="dial" role="menu" aria-label="衛星選單"><div class="din"><svg viewBox="-250 -250 500 500"><defs>
      <linearGradient id="rdlBody" gradientUnits="userSpaceOnUse" x1="-160" y1="-160" x2="160" y2="160"><stop offset="0" stop-color="var(--b0)"/><stop offset=".45" stop-color="var(--b1)"/><stop offset="1" stop-color="var(--b2)"/></linearGradient>
      <linearGradient id="rdlHalo" gradientUnits="userSpaceOnUse" spreadMethod="reflect"><stop offset="0" stop-color="var(--c1)"/><stop offset=".3" stop-color="var(--c2)"/><stop offset=".52" stop-color="var(--c3)"/><stop offset=".8" stop-color="var(--c4)"/><stop offset="1" stop-color="var(--c3)"/></linearGradient>
      <filter id="rdlBlur" x="-40%" y="-40%" width="180%" height="180%"><feGaussianBlur stdDeviation="7"/></filter><filter id="rdlSoft" x="-20%" y="-20%" width="140%" height="140%"><feGaussianBlur stdDeviation="1"/></filter></defs>
      <g class="ticks"></g><g class="outer"></g><g class="inner"></g></svg><div class="hub" aria-live="polite"></div></div></div>
      <div class="ring halo"></div><div class="pill"></div><div class="hint"></div><form class="say"><b></b><textarea aria-label="要說的話"></textarea><p><span>Enter 送出，Shift＋Enter 換行</span><button>送出</button></p></form>`;
    document.body.append(root);
    ticks = Array.from({ length: 72 }, () => el("line", { class: "tick" }, $(".ticks")));
    root.addEventListener("contextmenu", e => e.preventDefault());
    root.addEventListener("pointermove", move); root.addEventListener("pointerup", up); root.addEventListener("pointerdown", press);
    root.addEventListener("pointercancel", () => { down = null; $(".ring").classList.remove("on"); });
    const f = $(".say"), t = $(".say textarea");
    f.onsubmit = e => { e.preventDefault(); sendSay(); };
    t.onkeydown = e => { if (e.key === "Enter" && !e.shiftKey && !e.isComposing && e.keyCode !== 229) { e.preventDefault(); sendSay(); } };
  }
  function makeSeg(p, item, outer, v, born) {
    const g = el("g", { class: "seg", role: "menuitem", "aria-label": item.k }, p), cr = outer ? CORNER2 : CORNER;
    const s = { g, item, outer, cr, born, v: v.map(x => spring(x)), q: spring(0), lb: spring(1), o: spring(0, 1), glow: spring(0) };
    s.hg = el("path", { class: "g", filter: "url(#rdlBlur)", "stroke-width": cr * 2 + 14 }, g); s.hh = el("path", { class: "h", filter: "url(#rdlSoft)", "stroke-width": cr * 2 + 4 }, g); s.f = el("path", { class: "f", "stroke-width": cr * 2 }, g); s.b = el("path", { class: "b", "stroke-width": cr * 2 }, g);
    s.lab = el("g", { class: "lab" }, g); if (item.ic) s.ic = el("path", { class: "ic", d: item.ic }, s.lab);
    const fs = Math.max(13, 11 / C.k), L = item.l || [item.t || item.k]; s.flat = el("text", { "font-size": fs }, s.lab);
    L.forEach((t, i) => { el("tspan", { x: 0, y: outer ? fs * .36 + (i - (L.length - 1) / 2) * fs * 1.25 : 18 }, s.flat).textContent = t; }); return s;
  }
  /** 圓盤放哪：上避開工具列、下避開說明字、左右留 16；窄視窗直接置中 */
  function place(s) {
    const top = 56, bot = innerHeight - 52, k = Math.min(1, (innerWidth - SAFE * 2) / (2 * M), (bot - top) / (2 * M)), m = M * k, mid = (a, v, b) => a > b ? (a + b) / 2 : Math.max(a, Math.min(b, v));
    return { k, x: innerWidth < 600 ? innerWidth / 2 : mid(SAFE + m, s.x, innerWidth - SAFE - m), y: mid(top + m, s.y, bot - m) };
  }
  function open(s, post) {
    build(); close(); send = post; cur = { moons: [], ...s, busy: s.status === "進行中" };
    C = place(cur); const k = C.k, now = performance.now();
    $(".dial").style.transform = `translate(${C.x}px,${C.y}px) scale(${k})`; $(".hub").style.setProperty("--small", Math.max(12, 11 / k) + "px");
    for (const c of [".inner", ".outer", ".hub", ".lead"]) $(c).replaceChildren();
    $(".pill").classList.remove("on"); hubKey = ""; subs = []; sel = sub = -1; armed = false; ang = null; outS = spring(0);
    segs = ACTS.map((a, i) => makeSeg($(".inner"), a, false, [i * NOM - 8, i * NOM + 8, IN, IN + 28], now + (still.matches ? 0 : i * 28)));      // 從正上方順時針一格一格長出來
    offs();
    if (Math.hypot(C.x - s.x, C.y - s.y) > (R3 + 24) * k) { el("line", { x1: s.x, y1: s.y, x2: C.x, y2: C.y }, $(".lead")); el("circle", { cx: s.x, cy: s.y, r: 16 }, $(".lead")); }
    root.classList.add("on", "dialOn"); down = { x: s.px, y: s.py, moved: false }; pt = { x: s.px, y: s.py, live: false }; ring(s.px, s.py);
    layout(); hub(0); hint(); lastT = now; kick();
    send({ action: "orbit", cmd: `radial:${[C.x - M * k, C.y - M * k, 2 * M * k, 2 * M * k].map(Math.round).join(",")}` });
    send({ action: "satFacts", sessionId: cur.sid });
  }
  function close(quiet) {
    if (!cur) return; cur = null; down = null; root.classList.remove("on", "dialOn", "sayOn"); $(".ring").classList.remove("on"); $(".lead").replaceChildren(); $(".say textarea").value = "";
    if (!quiet) send({ action: "orbit", cmd: "radial:" });
  }
  function offs() { segs.forEach(g => { g.off = g.item.off?.(cur) || ""; g.g.classList.toggle("off", !!g.off); g.g.setAttribute("aria-disabled", String(!!g.off)); }); }
  function facts(o) {      // 晚一點才到：換灰／不灰、換數字，不動使用者正在選的那格
    if (!cur || !o || o.sid !== cur.sid) return; Object.assign(cur, o); if (root.classList.contains("sayOn")) return;
    const was = segs.map(g => !!g.off); offs(); const i = sel, j = sub;
    if (i >= 0 && (was[i] !== !!segs[i].off || (ACTS[i].sub && !segs[i].off && ACTS[i].sub(cur).map(x => x.id).join() !== subs.map(x => x.item.id).join()))) { sel = -1; sub = -1; subs = []; $(".outer").replaceChildren(); pick(i, j < subs.length ? j : -1, true); }
    else { layout(); hub(0); hint(); kick(); }
  }
  function layout() {
    const live = sel >= 0 && !segs[sel].off;
    segs.forEach((g, i) => {
      let d = live ? norm((i - sel) * NOM) / NOM : 0; if (d === -N / 2) d = N / 2; const f = FISH[Math.abs(d)], on = live && i === sel; let c = i * NOM, w = NOM, r = IDLE;
      if (live) { c = sel * NOM; for (let n = 0; n < Math.abs(d); n++) c += Math.sign(d) * (FISH[n].w + FISH[n + 1].w) / 2; w = f.w; r = f.r; }
      c += Math.round(((g.v[0][0] + g.v[1][0]) / 2 - c) / 360) * 360;
      [c - w / 2, c + w / 2, IN, r].forEach((x, n) => g.v[n][2] = x); g.q[2] = on ? 1 : 0; g.glow[2] = on && sub < 0 ? 1 : 0; g.lb[2] = !live || Math.abs(d) <= 1 ? 1 : 0;
      g.g.classList.toggle("sel", on); if (on) g.g.parentNode.append(g.g);
    });
    subs.forEach((g, i) => { const c = sel * NOM + (i - (subs.length - 1) / 2) * SUBW, on = i === sub; [c - SUBW / 2, c + SUBW / 2, R2, R3].forEach((x, n) => g.v[n][2] = x); g.q[2] = g.glow[2] = on ? 1 : 0; g.g.classList.toggle("sel", on); if (on) g.g.parentNode.append(g.g); });
    outS[2] = subs.length ? 1 : 0; if (subs.length) { outC = sel * NOM; outW = subs.length * SUBW; }
  }
  function pick(i, j, calm) {
    if (i === sel && j === sub) return;
    const dir = calm ? 0 : i === sel ? Math.sign(j - sub) || 1 : sel < 0 ? (norm(i * NOM) < 0 ? -1 : 1) : i < 0 ? (norm(sel * NOM) < 0 ? 1 : -1) : Math.sign(norm((i - sel) * NOM)) || 1; armed = false;
    if (i !== sel) { $(".outer").replaceChildren(); const a = i >= 0 && !segs[i].off && ACTS[i].sub?.(cur), now = performance.now();
      subs = (a || []).map((x, n) => { const c = i * NOM + (n - (a.length - 1) / 2) * SUBW; return makeSeg($(".outer"), x, true, [c - 12, c + 12, 136, 164], now + (still.matches ? 0 : 40 + n * 20)); }); }
    sel = i; sub = subs.length ? j : -1; layout(); hub(dir); hint(); kick();
  }
  /** 中央：新內容從移動的方向沿弧線滑進來，舊的從另一邊滑出去（dir 0＝直接換） */
  function hub(dir) {
    const a = ACTS[sel], o = subs[sub]?.item, off = segs[sel]?.off;
    const [b, d] = armed ? ["確定？", `再點一下：\n${o ? o.k : a.k}`] : o ? [o.big, o.d] : off ? [a.k, off] : a ? [String(a.big(cur)), a.d(cur)] : ["要做什麼？", `${short(cur.name, 12)}\n${cur.status || ""}`];
    if (hubKey === b + d) return; hubKey = b + d;
    for (const x of [...$(".hub").children]) { if (x.className === "out" || !dir || still.matches) x.remove(); else { x.className = "out"; x.style.animation = ""; x.style.setProperty("--d", dir); x.onanimationend = () => x.remove(); } }
    const box = document.createElement("div"), h = document.createElement("b"), t = document.createElement("span"); h.textContent = b; t.textContent = d; if (!/^[\d%]+$/.test(b)) h.className = "w"; box.style.setProperty("--d", dir); if (!dir) box.style.animation = "none"; box.append(h, t); $(".hub").append(box);
  }
  function hint() { const a = ACTS[sel]; $(".hint").textContent = armed ? "這個動作要多點一下，避免滑過去就送出" : sub >= 0 ? `${a.k}：${subs[sub].item.k}` : subs.length ? `${a.k}。再往外拉，看更多選擇` : a ? a.k : "往想要的方向移動。點中間或按 Esc 取消"; }

  function kick() { if (!raf) raf = requestAnimationFrame(step); }
  function step(now) {
    raf = 0; if (!cur) return; const dt = Math.max(.001, Math.min(.034, (now - lastT) / 1000)); lastT = now; let busy = false;
    for (const g of [...segs, ...subs]) {
      if (now < g.born) { g.g.style.opacity = 0; busy = true; continue; }
      for (const s of [...g.v, g.q, g.lb, g.o, g.glow]) { tick(s, dt); if (Math.abs(s[2] - s[0]) > .002 || Math.abs(s[1]) > .01) busy = true; }
      const [a, b, r0, r1] = g.v.map(x => x[0]), p = sector(a, b, r0, r1, g.cr), m = (a + b) / 2, r = (r0 + r1) / 2, qv = Math.max(0, Math.min(1, g.q[0])), lb = Math.max(0, Math.min(1, g.lb[0])), gl = Math.max(0, Math.min(1, g.glow[0]));
      g.g.style.opacity = Math.min(1, g.o[0]); for (const x of [g.f, g.b, g.hg, g.hh]) x.setAttribute("d", p);
      g.b.style.opacity = qv; g.hg.style.opacity = gl * .9; g.hh.style.opacity = gl;
      const [x, y] = at(r, m), put = (e, dy, z) => e.setAttribute("transform", `translate(${x.toFixed(2)} ${(y + dy).toFixed(2)})${z}`);
      put(g.flat, 0, ` scale(${(1 + (g.outer ? 0 : .12) * qv).toFixed(3)})`); g.flat.style.opacity = g.outer ? 1 : lb; if (g.ic) put(g.ic, -10 * lb - 2 * qv, ` scale(${(1 + .12 * qv).toFixed(3)}) translate(-11 -11)`);
    }
    tick(outS, dt); if (Math.abs(outS[2] - outS[0]) > .002) busy = true;
    drawTicks(now);
    const hot = subs[sub] || segs[sel];      // 光邊慢慢轉
    if (hot && !hot.off) { const [x, y] = at((hot.v[2][0] + hot.v[3][0]) / 2, (hot.v[0][0] + hot.v[1][0]) / 2), L = hot.outer ? 36 : 62, t = (still.matches ? 40 : now * .05) * RAD, h = $("#rdlHalo");
      h.setAttribute("x1", x - L * Math.cos(t)); h.setAttribute("y1", y - L * Math.sin(t)); h.setAttribute("x2", x + L * Math.cos(t)); h.setAttribute("y2", y + L * Math.sin(t)); if (!still.matches) busy = true; }
    if (busy) kick();
  }
  /** 72 條刻度平均分給六格：格子被擠小，刻度就跟著變密 */
  function drawTicks(now) {
    const per = 72 / N;
    ticks.forEach((t, i) => {
      const g = segs[Math.floor(i / per)], f = (i % per) / per, e = Math.abs(f - .5) * 2, nb = segs[(Math.floor(i / per) + (f < .5 ? N - 1 : 1)) % N], a = lerp(g.v[0][0], g.v[1][0], f);
      const far = Math.max(0, Math.min(1, (outW / 2 + 10 - Math.abs(norm(a - outC))) / 10)) * Math.max(0, outS[0]), r = lerp(lerp(g.v[3][0], nb.v[3][0], e * e / 2) + 12, R3 + 12, far);
      const near = ang == null ? 99 : Math.abs(norm(a - ang)), hot = near < 3.2, major = i % 3 === 0, L = (major ? 8 : 4) + (near < 16 ? (16 - near) * .3 : 0), [x1, y1] = at(r, a), [x2, y2] = at(r + L, a);
      t.setAttribute("x1", x1); t.setAttribute("y1", y1); t.setAttribute("x2", x2); t.setAttribute("y2", y2); t.setAttribute("stroke-width", hot ? 2 : major ? 1.4 : 1); t.style.opacity = (now < g.born ? 0 : Math.min(1, g.o[0])) * (hot ? 1 : major ? .42 : .2); t.classList.toggle("hot", hot);
    });
  }

  function ring(x, y) { $(".ring").style.transform = `translate(${x}px,${y}px)`; $(".ring").classList.toggle("on", !!down); }
  function locate(x, y, from) {      // from＝按住拖拉：方向從按下的位置算，圓盤被推離邊緣時也一樣
    if (from) { x += C.x - from.x; y += C.y - from.y; }
    const dx = (x - C.x) / C.k, dy = (y - C.y) / C.k, r = Math.hypot(dx, dy), a = Math.atan2(dx, -dy) / RAD; ang = r < 12 ? null : a;
    if (r < IN - 8) return [-1, -1];
    if (subs.length && r > FISH[0].r + 2) { const rel = norm(a - sel * NOM), half = subs.length * SUBW / 2; if (Math.abs(rel) < half + 6 && r < R3 + 52) return [sel, Math.max(0, Math.min(subs.length - 1, Math.floor((rel + half) / SUBW)))]; }
    if (r > FISH[0].r + 56) return [-1, -1];
    if (sel >= 0 && Math.abs(norm(a - sel * NOM)) < NOM / 2 + 4) return [sel, -1];      // 交界多留 4 度，不會來回跳
    return [((Math.round(a / NOM) % N) + N) % N, -1];
  }
  const dialing = () => cur && root.classList.contains("dialOn");
  function move(e) {
    if (!dialing()) return; ring(e.clientX, e.clientY);
    if (!pt.live) { if (Math.hypot(e.clientX - pt.x, e.clientY - pt.y) < 6) return; pt.live = true; }
    if (down && Math.hypot(e.clientX - down.x, e.clientY - down.y) > 24) down.moved = true;
    pick(...locate(e.clientX, e.clientY, down)); kick();
  }
  function up(e) {
    if (!dialing() || !down) return; const d = down; down = null; $(".ring").classList.remove("on");
    if (!d.moved) { pick(-1, -1); ang = null; pt = { x: e.clientX, y: e.clientY, live: false }; kick(); }
    else { pick(...locate(e.clientX, e.clientY, d)); pt = { x: e.clientX, y: e.clientY, live: false }; if (sel < 0) close(); else commit(true); }
  }
  function press(e) {
    if (!cur || e.target.closest(".say")) return; e.stopPropagation();
    if (!dialing()) return close();      // 輸入框開著：點旁邊＝取消
    if (down) { down = null; $(".ring").classList.remove("on"); }      // 上一次放開沒收到（很少見）：這一下重新算
    if (e.button !== 0) { if (e.button === 2) close(); return; }
    pt.live = true; pick(...locate(e.clientX, e.clientY)); if (sel < 0) close(); else commit(false);
  }
  function commit(dragged) {
    const g = segs[sel], a = ACTS[sel], o = subs[sub]?.item; if (g.off) return;
    if ((o || a).ask && !armed && (dragged || Math.hypot(C.x - cur.x, C.y - cur.y) > 60 * C.k)) { armed = true; hub(1); hint(); return; }      // 拖放、或圓盤被推開（游標可能一開始就停在上面）：多問一次
    if (a.id === "say") return sayBox();
    const s = cur, sid = s.sid, id = o?.id ?? (a.id === "open" ? a.sub(s)[0]?.id : a.id === "wrap" ? "close" : undefined), item = o || (a.id === "open" ? a.sub(s)[0] : null);
    close(); pill(a, item ? item.k : a.k, s); send({ action: "satAct", sessionId: sid, act: a.id, sub: id ?? "" });
  }
  function pill(a, label, s) {
    const p = $(".pill"); p.classList.remove("on"); p.innerHTML = `<i class="halo"></i><svg viewBox="0 0 22 22"><path d="${a.ic}"/></svg><span></span><em></em>`; p.children[2].textContent = label; p.children[3].textContent = s.name;
    p.style.left = Math.max(40, Math.min(innerWidth - 40 - p.offsetWidth, C.x - p.offsetWidth / 2)) + "px"; p.style.top = C.y - 24 + "px"; void p.offsetWidth; p.classList.add("on");
  }
  function sayBox() {
    root.classList.remove("dialOn"); root.classList.add("sayOn"); $(".lead").replaceChildren(); const f = $(".say"); f.firstChild.textContent = `跟 ${cur.name} 說`;
    f.style.left = Math.max(16, Math.min(innerWidth - 16 - f.offsetWidth, C.x - f.offsetWidth / 2)) + "px"; f.style.top = Math.max(56, Math.min(innerHeight - 16 - f.offsetHeight, C.y - f.offsetHeight / 2)) + "px"; $(".say textarea").focus();
  }
  function sendSay() { const text = $(".say textarea").value.trim(); if (!text || !cur) return; const s = cur; close(); pill(ACTS[0], "送給它", s); send({ action: "satAct", sessionId: s.sid, act: "say", sub: "", text }); }

  addEventListener("keydown", e => {      // 左右換格、上往外圈、下回來、Enter 選、Esc 取消；開著時別的快捷鍵（空白鍵講話⋯）不可以跟著動
    if (!cur) return; if (e.key === "Escape" && !e.isComposing && e.keyCode !== 229) { e.preventDefault(); e.stopImmediatePropagation(); close(); return; }
    if (!dialing()) return; e.stopImmediatePropagation(); e.preventDefault(); const d = { ArrowRight: 1, ArrowLeft: -1 }[e.key];
    if (d) { if (sub >= 0) pick(sel, Math.max(0, Math.min(subs.length - 1, sub + d))); else pick(sel < 0 ? 0 : (sel + d + N) % N, -1); }
    else if (e.key === "ArrowUp" && subs.length && sub < 0) pick(sel, 0); else if (e.key === "ArrowDown") pick(sel, -1);
    else if (e.key === "Enter" && !e.repeat && sel >= 0) commit(false); else return;
    if (sel >= 0) ang = sel * NOM + (sub >= 0 ? (sub - (subs.length - 1) / 2) * SUBW : 0); kick();
  }, true);
  addEventListener("resize", () => close());
  window.Radial = { open, facts, close, get isOpen() { return !!cur; },
    state: () => ({ open: !!cur, sel: ACTS[sel]?.id ?? null, sub: subs[sub]?.item.id ?? null, armed, off: segs.map(g => !!g.off), C: { ...C }, hub: cur ? $(".hub").lastElementChild?.innerText : "", box: !!cur && root.classList.contains("sayOn") }) };      // 測試
})();
