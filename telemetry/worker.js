// Orbit42 匿名使用統計收件端（Cloudflare Worker＋D1，binding 名 DB）
//   POST /v1/ping   App 每天最多送一次；格式不對就 400，對了 204。不讀、不存 IP 和任何 header
//   GET  /v1/stats  Authorization: Bearer <STATS_TOKEN>（Worker secret）⇒ 最近 30 天每天幾台在用、版本、晶片、各家衛星數
//   POST /v1/bug    11-30：當機（App 整理過、已去名字）或使用者按「回報問題…」寫的；一台一天最多 20 筆
//   GET  /v1/triage 11-30：同一個密碼 ⇒ 最近 14 天：當機分組、錯誤次數、功能使用、手動回報（orbit triage 排成待修清單）
// 11-29 T1129212158-2
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const SHORT = /^[0-9A-Za-z._-]{1,20}$/;
const EVENT = /^[a-z0-9._]{1,40}$/;

function bad(msg) { return new Response(msg, { status: 400 }); }
function count(n) { return Number.isInteger(n) && n >= 0 && n <= 500 ? n : null; }

async function ping(req, env) {
  if ((req.headers.get("content-type") || "").split(";")[0] !== "application/json") return bad("json only");
  const text = await req.text();
  if (text.length > 8192) return bad("too big");
  let b; try { b = JSON.parse(text); } catch { return bad("bad json"); }
  const s = (b && b.satellites) || {};
  const row = {
    id: b.install_id, day: b.day, version: b.version, macos: b.macos, arch: b.arch,
    claude: count(s.claude), chatgpt: count(s.chatgpt), antigravity: count(s.antigravity),
  };
  if (typeof row.id !== "string" || !UUID.test(row.id)) return bad("install_id");
  if (typeof row.day !== "string" || !DAY.test(row.day)) return bad("day");
  const age = (Date.now() - Date.parse(row.day + "T00:00:00Z")) / 86400000;
  if (!(age > -2 && age < 400)) return bad("day range");
  for (const k of ["version", "macos"]) if (typeof row[k] !== "string" || !SHORT.test(row[k])) return bad(k);
  if (row.arch !== "arm64" && row.arch !== "x86_64") return bad("arch");
  if (row.claude === null || row.chatgpt === null || row.antigravity === null) return bad("satellites");
  // 11-30 各功能用了幾次（舊版 App 沒帶就是空的）
  const ev = (b && b.events) || {};
  if (typeof ev !== "object" || Array.isArray(ev)) return bad("events");
  const evs = Object.entries(ev);
  if (evs.length > 60) return bad("events");
  for (const [k, v] of evs) if (!EVENT.test(k) || !Number.isInteger(v) || v < 0 || v > 100000) return bad("event " + k);
  await env.DB.prepare(
    `INSERT INTO pings (install_id, day, version, macos, arch, claude, chatgpt, antigravity, received)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
     ON CONFLICT (install_id, day) DO UPDATE SET version=?3, macos=?4, arch=?5, claude=?6, chatgpt=?7, antigravity=?8, received=?9`
  ).bind(row.id, row.day, row.version, row.macos, row.arch, row.claude, row.chatgpt, row.antigravity, new Date().toISOString()).run();
  const stmts = [env.DB.prepare("DELETE FROM events WHERE install_id = ?1 AND day = ?2").bind(row.id, row.day)];
  for (const [k, v] of evs) stmts.push(env.DB.prepare("INSERT INTO events (install_id, day, name, n) VALUES (?1, ?2, ?3, ?4)").bind(row.id, row.day, k, v));
  await env.DB.batch(stmts);
  return new Response(null, { status: 204 });
}

async function bug(req, env) {
  if ((req.headers.get("content-type") || "").split(";")[0] !== "application/json") return bad("json only");
  const text = await req.text();
  if (text.length > 8192) return bad("too big");
  let b; try { b = JSON.parse(text); } catch { return bad("bad json"); }
  if (!b || typeof b.install_id !== "string" || !UUID.test(b.install_id)) return bad("install_id");
  if (typeof b.day !== "string" || !DAY.test(b.day)) return bad("day");
  for (const k of ["version", "macos"]) if (typeof b[k] !== "string" || !SHORT.test(b[k])) return bad(k);
  if (b.arch !== "arm64" && b.arch !== "x86_64") return bad("arch");
  if (b.kind !== "crash" && b.kind !== "manual") return bad("kind");
  if (typeof b.signature !== "string" || !b.signature || b.signature.length > 320) return bad("signature");
  if (typeof b.detail !== "string" || !b.detail || b.detail.length > 2100) return bad("detail");
  const today = new Date().toISOString().slice(0, 10);
  const n = (await env.DB.prepare("SELECT COUNT(*) AS n FROM bugs WHERE install_id = ?1 AND substr(received, 1, 10) = ?2").bind(b.install_id, today).first()).n;
  if (n >= 20) return new Response("too many", { status: 429 });
  await env.DB.prepare(
    "INSERT INTO bugs (install_id, day, version, macos, arch, kind, signature, detail, received) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)"
  ).bind(b.install_id, b.day, b.version, b.macos, b.arch, b.kind, b.signature, b.detail, new Date().toISOString()).run();
  return new Response(null, { status: 204 });
}

async function triage(req, env) {
  const auth = req.headers.get("authorization") || "";
  if (!env.STATS_TOKEN || auth !== "Bearer " + env.STATS_TOKEN) return new Response("unauthorized", { status: 401 });
  const since = new Date(Date.now() - 14 * 86400000).toISOString().slice(0, 10);
  const q = (sql) => env.DB.prepare(sql).bind(since).all().then((r) => r.results);
  return Response.json({
    since,
    active: (await env.DB.prepare("SELECT COUNT(DISTINCT install_id) AS n FROM pings WHERE day >= ?1").bind(since).first()).n,
    crashes: await q(`SELECT signature, COUNT(*) AS n, COUNT(DISTINCT install_id) AS installs, MAX(version) AS version,
                             MIN(day) AS first, MAX(day) AS last, MAX(detail) AS sample
                      FROM bugs WHERE kind = 'crash' AND day >= ?1 GROUP BY signature ORDER BY installs DESC, n DESC LIMIT 20`),
    errors: await q(`SELECT name, SUM(n) AS n, COUNT(DISTINCT install_id) AS installs FROM events
                     WHERE day >= ?1 AND name LIKE 'err.%' GROUP BY name ORDER BY installs DESC, n DESC`),
    features: await q(`SELECT name, SUM(n) AS n, COUNT(DISTINCT install_id) AS installs FROM events
                       WHERE day >= ?1 AND name NOT LIKE 'err.%' GROUP BY name ORDER BY n DESC`),
    reports: await q(`SELECT day, version, macos, detail FROM bugs WHERE kind = 'manual' AND day >= ?1 ORDER BY id DESC LIMIT 30`),
  });
}

async function stats(req, env) {
  const auth = req.headers.get("authorization") || "";
  if (!env.STATS_TOKEN || auth !== "Bearer " + env.STATS_TOKEN) return new Response("unauthorized", { status: 401 });
  const since = new Date(Date.now() - 30 * 86400000).toISOString().slice(0, 10);
  const q = (sql) => env.DB.prepare(sql).bind(since).all().then((r) => r.results);
  return Response.json({
    since,
    installs_total: (await env.DB.prepare("SELECT COUNT(DISTINCT install_id) AS n FROM pings").first()).n,
    daily: await q(`SELECT day, COUNT(*) AS active, SUM(claude) AS claude, SUM(chatgpt) AS chatgpt, SUM(antigravity) AS antigravity,
                           SUM(claude + chatgpt + antigravity > 0) AS used_satellites
                    FROM pings WHERE day >= ?1 GROUP BY day ORDER BY day`),
    versions: await q("SELECT version, COUNT(DISTINCT install_id) AS installs FROM pings WHERE day >= ?1 GROUP BY version ORDER BY installs DESC"),
    macos: await q("SELECT macos, COUNT(DISTINCT install_id) AS installs FROM pings WHERE day >= ?1 GROUP BY macos ORDER BY installs DESC"),
    arch: await q("SELECT arch, COUNT(DISTINCT install_id) AS installs FROM pings WHERE day >= ?1 GROUP BY arch"),
  });
}

export default {
  async fetch(req, env) {
    const { pathname } = new URL(req.url);
    if (req.method === "POST" && pathname === "/v1/ping") return ping(req, env);
    if (req.method === "GET" && pathname === "/v1/stats") return stats(req, env);
    if (req.method === "POST" && pathname === "/v1/bug") return bug(req, env);
    if (req.method === "GET" && pathname === "/v1/triage") return triage(req, env);
    return new Response("not found", { status: 404 });
  },
};
