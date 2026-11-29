#!/usr/bin/env python3
"""部署 Orbit42 匿名使用統計（Cloudflare Worker＋D1），不用 wrangler／node，只用 Cloudflare API。

  CLOUDFLARE_API_TOKEN=… CLOUDFLARE_ACCOUNT_ID=… python3 -I telemetry/deploy.py

token 要有：Account › Workers Scripts:Edit、Account › D1:Edit、Account › Workers Subdomain 讀（workers.dev 網址）。
做的事（重跑安全：已有的就沿用）：
  1. 建 D1 資料庫 orbit42-telemetry、套 telemetry/schema.sql
  2. 上傳 telemetry/worker.js 成 Worker orbit42-telemetry，綁 DB
  3. 開 workers.dev 網址
  4. 第一次會產生 STATS_TOKEN（看統計用的密碼）設成 Worker secret，並存到
     ~/Library/Application Support/Orbit42/telemetry-admin.json（只有自己讀得到；不進 repo）
  5. 印出收件網址 ⇒ 填進 Support/Info.plist 的 OrbitTelemetryURL
11-29 T1129212158-2
"""
import json, os, secrets, sys, urllib.request, urllib.error, uuid

HERE = os.path.dirname(os.path.abspath(__file__))
NAME = "orbit42-telemetry"
API = "https://api.cloudflare.com/client/v4"
TOKEN = os.environ.get("CLOUDFLARE_API_TOKEN", "")
ACC = os.environ.get("CLOUDFLARE_ACCOUNT_ID", "")
ADMIN = os.path.expanduser("~/Library/Application Support/Orbit42/telemetry-admin.json")


def call(method, path, body=None, raw=None, ctype="application/json"):
    data = raw if raw is not None else (json.dumps(body).encode() if body is not None else None)
    req = urllib.request.Request(API + path, data=data, method=method,
                                 headers={"Authorization": "Bearer " + TOKEN, "Content-Type": ctype})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            out = json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        out = json.loads(e.read() or b"{}")
    if not out.get("success", False):
        sys.exit(f"Cloudflare API 失敗：{method} {path}\n{json.dumps(out.get('errors'), ensure_ascii=False)}")
    return out.get("result")


def main():
    if not TOKEN or not ACC:
        sys.exit("要先設 CLOUDFLARE_API_TOKEN 和 CLOUDFLARE_ACCOUNT_ID")
    a = f"/accounts/{ACC}"
    # 1. D1
    dbs = call("GET", f"{a}/d1/database?name={NAME}") or []
    db = next((d for d in dbs if d.get("name") == NAME), None) or call("POST", f"{a}/d1/database", {"name": NAME})
    db_id = db["uuid"]
    call("POST", f"{a}/d1/database/{db_id}/query", {"sql": open(os.path.join(HERE, "schema.sql"), encoding="utf-8").read()})
    print(f"D1：{NAME}（{db_id}）資料表就緒")
    # 2. Worker（ES module＋D1 binding）
    meta = {"main_module": "worker.js", "compatibility_date": "2025-09-01",
            "bindings": [{"type": "d1", "name": "DB", "id": db_id}], "keep_bindings": ["secret_text"]}
    b = "----orbit42" + uuid.uuid4().hex
    parts = [
        (f'--{b}\r\nContent-Disposition: form-data; name="metadata"; filename="metadata.json"\r\n'
         f"Content-Type: application/json\r\n\r\n{json.dumps(meta)}\r\n").encode(),
        (f'--{b}\r\nContent-Disposition: form-data; name="worker.js"; filename="worker.js"\r\n'
         f"Content-Type: application/javascript+module\r\n\r\n").encode()
        + open(os.path.join(HERE, "worker.js"), "rb").read() + b"\r\n",
        f"--{b}--\r\n".encode(),
    ]
    call("PUT", f"{a}/workers/scripts/{NAME}", raw=b"".join(parts), ctype=f"multipart/form-data; boundary={b}")
    print(f"Worker：{NAME} 已上傳")
    # 3. workers.dev
    call("POST", f"{a}/workers/scripts/{NAME}/subdomain", {"enabled": True, "previews_enabled": False})
    sub = call("GET", f"{a}/workers/subdomain")["subdomain"]
    url = f"https://{NAME}.{sub}.workers.dev"
    # 4. STATS_TOKEN（已有就沿用）
    admin = {}
    if os.path.exists(ADMIN):
        admin = json.load(open(ADMIN))
    if not admin.get("stats_token"):
        admin["stats_token"] = secrets.token_urlsafe(32)
    admin["url"] = url
    call("PUT", f"{a}/workers/scripts/{NAME}/secrets", {"name": "STATS_TOKEN", "text": admin["stats_token"], "type": "secret_text"})
    os.makedirs(os.path.dirname(ADMIN), exist_ok=True)
    fd = os.open(ADMIN, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        json.dump(admin, f, indent=2)
    print(f"看統計的密碼存在 {ADMIN}（權限 600）")
    print(f"收件網址（填進 Support/Info.plist 的 OrbitTelemetryURL）：{url}/v1/ping")


if __name__ == "__main__":
    main()
