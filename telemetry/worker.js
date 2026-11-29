// Orbit42 匿名使用統計收件端（Cloudflare Worker＋D1，binding 名 DB）
//   POST /v1/ping   App 每天最多送一次；格式不對就 400，對了 204。不讀、不存 IP 和任何 header
//   GET  /v1/stats  Authorization: Bearer <STATS_TOKEN>（Worker secret）⇒ 最近 30 天每天幾台在用、版本、晶片、各家衛星數
// 11-29 T1129212158-2
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const DAY = /^\d{4}-\d{2}-\d{2}$/;
const SHORT = /^[0-9A-Za-z._-]{1,20}$/;

function bad(msg) { return new Response(msg, { status: 400 }); }
function count(n) { return Number.isInteger(n) && n >= 0 && n <= 500 ? n : null; }

async function ping(req, env) {
  if ((req.headers.get("content-type") || "").split(";")[0] !== "application/json") return bad("json only");
  const text = await req.text();
  if (text.length > 1024) return bad("too big");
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
  await env.DB.prepare(
    `INSERT INTO pings (install_id, day, version, macos, arch, claude, chatgpt, antigravity, received)
     VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9)
     ON CONFLICT (install_id, day) DO UPDATE SET version=?3, macos=?4, arch=?5, claude=?6, chatgpt=?7, antigravity=?8, received=?9`
  ).bind(row.id, row.day, row.version, row.macos, row.arch, row.claude, row.chatgpt, row.antigravity, new Date().toISOString()).run();
  return new Response(null, { status: 204 });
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
    return new Response("not found", { status: 404 });
  },
};
