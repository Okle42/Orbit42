// 文件面板（md.html）：Markdown／純文字／CSV 排版。原生端呼叫 mdShow／mdTheme；測試讀 mdState
(() => {
  "use strict";
  let last = null, theme = "dark", mmSeq = 0;

  const esc = s => s.replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));

  // 文件裡夾帶的 HTML：script、iframe 這類拿掉，on* 屬性、javascript: 連結拿掉（CSP 也會擋，這裡是第二道）
  function clean(root) {
    root.querySelectorAll("script, iframe, frame, frameset, object, embed, link, meta, base, form, input:not([type=checkbox]), button, textarea, select").forEach(e => e.remove());
    root.querySelectorAll("*").forEach(e => {
      for (const a of [...e.attributes]) {
        const n = a.name.toLowerCase(), v = a.value.trim().toLowerCase();
        if (n.startsWith("on") || n === "srcdoc" || n === "formaction") e.removeAttribute(a.name);
        else if ((n === "href" || n === "src" || n === "xlink:href") && /^(javascript|vbscript|data:text\/html)/.test(v.replace(/\s+/g, ""))) e.removeAttribute(a.name);
      }
    });
    root.querySelectorAll("input[type=checkbox]").forEach(e => { e.disabled = true; });
  }

  // 標題加 id（GitHub 規則：小寫、空白變 -、拿掉標點；中文保留），[目錄](#xxx) 點得到
  function slugs(root) {
    const seen = {};
    root.querySelectorAll("h1, h2, h3, h4, h5, h6").forEach(h => {
      let s = h.textContent.trim().toLowerCase().replace(/[^\p{L}\p{N}\s_-]/gu, "").replace(/\s/g, "-");
      if (seen[s] !== undefined) { seen[s] += 1; s = `${s}-${seen[s]}`; } else seen[s] = 0;
      if (!h.id) h.id = s;
    });
  }

  function renderMd(text, main) {
    const renderer = new marked.Renderer(), code = renderer.code.bind(renderer);
    renderer.code = tok => {
      const lang = (tok.lang || "").trim().split(/\s+/)[0].toLowerCase();
      if (lang === "mermaid") return `<div class="mermaid" data-src="${esc(tok.text)}"></div>`;
      return code(tok);
    };
    main.innerHTML = marked.parse(text.replace(/^﻿/, ""), { gfm: true, breaks: false, renderer });
    clean(main); slugs(main);
    main.querySelectorAll("table").forEach(t => { const w = document.createElement("div"); w.className = "tbl"; t.replaceWith(w); w.append(t); });
    main.querySelectorAll("img").forEach(i => { i.addEventListener("error", () => { i.classList.add("broken"); i.title = "圖片讀不到：" + (i.getAttribute("src") || ""); if (!i.alt) i.alt = "（圖片讀不到）"; }); });
  }

  // CSV：引號、引號裡的逗號和換行都照規矩；數字欄靠右
  function parseCSV(text) {
    const rows = []; let row = [], f = "", q = false;
    const sep = (text.split("\n", 1)[0].match(/\t/g) || []).length > (text.split("\n", 1)[0].match(/,/g) || []).length ? "\t" : ",";
    for (let i = 0; i < text.length; i++) {
      const c = text[i];
      if (q) { if (c === '"') { if (text[i + 1] === '"') { f += '"'; i++; } else q = false; } else f += c; continue; }
      if (c === '"' && f === "") q = true;
      else if (c === sep) { row.push(f); f = ""; }
      else if (c === "\n" || c === "\r") { if (c === "\r" && text[i + 1] === "\n") i++; row.push(f); rows.push(row); row = []; f = ""; }
      else f += c;
    }
    if (f !== "" || row.length) { row.push(f); rows.push(row); }
    return rows;
  }
  function renderCSV(text, main) {
    const rows = parseCSV(text.replace(/^﻿/, ""));
    if (!rows.length) { main.innerHTML = '<p class="plain">（空的）</p>'; return; }
    const MAX = 5000, num = v => /^\s*[-+]?[\d,]*\.?\d+(e[-+]?\d+)?\s*%?\s*$/i.test(v);
    let h = '<div class="tbl"><table class="csv"><thead><tr>' + rows[0].map(c => `<th>${esc(c)}</th>`).join("") + "</tr></thead><tbody>";
    for (const r of rows.slice(1, MAX + 1)) h += "<tr>" + r.map(c => `<td${num(c) ? ' class="num"' : ""}>${esc(c)}</td>`).join("") + "</tr>";
    h += "</tbody></table></div>";
    if (rows.length - 1 > MAX) h += `<p class="plain">（只列前 ${MAX} 列，共 ${rows.length - 1} 列）</p>`;
    main.innerHTML = h;
  }

  async function drawMermaid(main) {
    const ns = [...main.querySelectorAll(".mermaid[data-src]")];
    if (!ns.length || !window.mermaid) return;
    mermaid.initialize({ startOnLoad: false, securityLevel: "strict", theme: theme === "light" ? "default" : "dark", fontFamily: "-apple-system, PingFang TC, sans-serif" });
    const my = ++mmSeq;
    for (const n of ns) {
      try {
        const { svg } = await mermaid.render(`mm${my}x${ns.indexOf(n)}`, n.dataset.src);
        if (my !== mmSeq) return;
        n.innerHTML = svg; n.dataset.ok = "1";
      } catch (e) {
        if (my !== mmSeq) return;
        n.dataset.ok = "0";
        n.innerHTML = `<div class="mmerr">Mermaid 圖畫不出來：${esc(String(e && e.message || e).split("\n")[0])}</div><pre><code>${esc(n.dataset.src)}</code></pre>`;
        document.querySelectorAll("[id^=dmm]").forEach(x => x.remove());      // mermaid 失敗時留在 body 的暫存節點
      }
    }
  }

  // {kind: md|txt|csv, text, base: 檔案所在資料夾的 file:// URL（結尾 /）, theme: dark|light, keep: 自動重載＝保留捲動位置}
  window.mdShow = o => {
    last = o; theme = o.theme === "light" ? "light" : "dark";
    document.documentElement.dataset.theme = theme;
    let b = document.querySelector("base"); if (!b) { b = document.createElement("base"); document.head.prepend(b); }
    b.href = o.base || "";
    const y = o.keep ? scrollY : 0, main = document.getElementById("doc");
    try {
      if (o.kind === "csv") renderCSV(o.text, main);
      else if (o.kind === "txt") main.innerHTML = `<pre class="plain">${esc(o.text)}</pre>`;
      else renderMd(o.text, main);
    } catch (e) { main.innerHTML = `<pre class="plain">${esc(o.text)}</pre>`; console.warn(e); }
    scrollTo(0, y);
    return drawMermaid(main).then(() => { if (o.keep) scrollTo(0, y); return true; });
  };
  window.mdTheme = t => {
    theme = t === "light" ? "light" : "dark"; document.documentElement.dataset.theme = theme;
    const main = document.getElementById("doc");
    main.querySelectorAll(".mermaid[data-src]").forEach(n => { n.innerHTML = ""; });
    return drawMermaid(main);
  };
  // 測試：畫出來的東西
  window.mdState = () => {
    const m = document.getElementById("doc"), imgs = [...m.querySelectorAll("img")];
    return JSON.stringify({ kind: last && last.kind, theme, h: m.querySelectorAll("h1,h2,h3,h4,h5,h6").length, tables: m.querySelectorAll("table").length,
      rows: m.querySelectorAll("tr").length, pre: m.querySelectorAll("pre").length, links: m.querySelectorAll("a[href]").length, lists: m.querySelectorAll("ul,ol").length,
      imgs: imgs.length, imgsOk: imgs.filter(i => i.complete && i.naturalWidth > 0).length, mermaid: m.querySelectorAll(".mermaid").length,
      mermaidOk: m.querySelectorAll('.mermaid[data-ok="1"] svg').length, scripts: m.querySelectorAll("script").length,
      text: m.textContent.length, firstH: (m.querySelector("h1,h2,h3") || {}).textContent || "", scrollY, height: document.documentElement.scrollHeight,
      fontSize: getComputedStyle(document.body).fontSize, color: getComputedStyle(document.body).color });
  };
  // 頁內 #錨點：自己捲，不走原生（<base> 會把 #x 解析成另一個網址）
  document.addEventListener("click", e => {
    const a = e.target.closest && e.target.closest("a[href]"); if (!a) return;
    const h = a.getAttribute("href");
    if (h && h.startsWith("#")) { e.preventDefault(); const t = document.getElementById(decodeURIComponent(h.slice(1))); if (t) t.scrollIntoView({ block: "start" }); }
  });
})();
