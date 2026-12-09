// 對話窗格（秘書／右側組員）剛送出那句話的氣泡：送出中 → 已送達／沒送出 → 消失。純邏輯，不碰 DOM（測試：Tests/Orbit42Tests/TalkPendingTests.swift）。
// T1209201941：舊做法只在 thread 有新行、而且 role==kang 的字「完全相同」才拿掉「送出中」，有兩個洞：
//   ① thread 沒新行就永遠不檢查（連 180 秒逾時也不看）⇒ 改成 C# 送完回 talkSent 就標已送達，另外 inbox.js 排計時器到期重畫；
//   ② 對方 transcript 會加前綴（【使用者從Orbit42回答你的問題】⋯）、包成跨 session 訊息、拆行 ⇒ 比對改成去前綴／去標籤、空白一律、contains。

export const TalkPending = {
  /** 送出後多久一定拿掉（秒）：transcript 一直沒出現也一樣 */
  timeout: 180,
  /** 沒送出的氣泡留多久（秒）：讓人看到「沒送出」，字已放回輸入框 */
  failedFor: 8,

  start(text, now, id) { return { id, text, at: now, state: "sending" }; },

  /** C# 回報這句送完了：ok＝送進終端機或送到對方 session；不然＝沒送出（拷貝、找不到人、秘書暖機中⋯） */
  ack(p, ok, now) { return p ? { ...p, state: ok ? "delivered" : "failed", ackAt: now } : p; },

  /** 比對用：拿掉 XML 標籤（跨 session 包裝）、開頭的【⋯】前綴、Orbit42 補的（Orbit42：⋯）尾巴，空白一律 */
  norm(s) {
    let t = String(s ?? "").replace(/<[^>]{0,400}>/g, " ");
    for (;;) { const u = t.replace(/^\s*【[^】\n]{0,40}】\s*/, ""); if (u === t) break; t = u; }
    return t.replace(/（Orbit42：[^）]*）\s*$/, "").replace(/\s+/g, " ").trim();
  },

  /** thread 裡這行是不是剛送的那句（對方可能加前綴、包起來，或只收到前半段） */
  same(lineText, text) {
    const a = this.norm(lineText), b = this.norm(text);
    if (!a || !b) return false;
    return a === b || a.includes(b) || (b.includes(a) && a.length >= Math.min(8, b.length));
  },

  /** 剛送的那句出現在 thread 了沒（只看使用者說的話；有時間的只看送出前 60 秒之後的，免得撞到以前講過的同一句） */
  seen(p, thread) {
    return (thread ?? []).some(l => l.role === "kang" && (l.at == null || Number(l.at) >= p.at - 60) && this.same(l.text, p.text));
  },

  /** 這一刻還要不要留著氣泡：null＝拿掉 */
  settle(p, thread, now) {
    if (!p) return null;
    if (now - p.at >= this.timeout) return null;
    if (p.state === "failed") return now - (p.ackAt ?? p.at) >= this.failedFor ? null : p;
    return this.seen(p, thread) ? null : p;
  },

  /** 幾秒後要再檢查一次（不靠 thread 變化）；沒氣泡回 null */
  nextCheck(p, now) {
    if (!p) return null;
    const until = p.state === "failed" ? Math.min(p.at + this.timeout, (p.ackAt ?? p.at) + this.failedFor) : p.at + this.timeout;
    return Math.max(0.2, until - now);
  },

  label(p) { return p?.state === "delivered" ? "已送達" : p?.state === "failed" ? "沒送出" : "送出中⋯"; },
};
