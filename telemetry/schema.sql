-- Orbit42 匿名使用統計（D1）。一台安裝一天最多一列；重送同一天只會覆蓋，不會重複算。
-- 不存 IP、帳號、路徑、對話內容。
CREATE TABLE IF NOT EXISTS pings (
  install_id  TEXT NOT NULL,          -- App 第一次打開時隨機產生的 UUID
  day         TEXT NOT NULL,          -- 這筆統計的是哪一天（使用者本機日期 yyyy-MM-dd）
  version     TEXT NOT NULL,
  macos       TEXT NOT NULL,
  arch        TEXT NOT NULL,          -- arm64 / x86_64
  claude      INTEGER NOT NULL DEFAULT 0,
  chatgpt     INTEGER NOT NULL DEFAULT 0,
  antigravity INTEGER NOT NULL DEFAULT 0,
  received    TEXT NOT NULL,          -- 伺服器收到的 UTC 時間
  PRIMARY KEY (install_id, day)
);
CREATE INDEX IF NOT EXISTS pings_day ON pings(day);

-- 11-30 二期：各功能用了幾次（只有事件名＋次數）。一台一天一個事件一列；重送同一天整天覆蓋
CREATE TABLE IF NOT EXISTS events (
  install_id TEXT NOT NULL,
  day        TEXT NOT NULL,
  name       TEXT NOT NULL,           -- 例：card.answer.mac、bg.resume、err.attach（err. 開頭＝錯誤）
  n          INTEGER NOT NULL,
  PRIMARY KEY (install_id, day, name)
);
CREATE INDEX IF NOT EXISTS events_day ON events(day);

-- 11-30 二期：當機（App 讀 macOS 當機報告整理後送）與使用者自己按「回報問題…」寫的。
-- 送出前 App 已經把名字、家目錄、email 換掉（Orbit42Core/BugReport.swift Scrub）
CREATE TABLE IF NOT EXISTS bugs (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  install_id TEXT NOT NULL,
  day        TEXT NOT NULL,           -- 發生那天（使用者本機日期）
  version    TEXT NOT NULL,
  macos      TEXT NOT NULL,
  arch       TEXT NOT NULL,
  kind       TEXT NOT NULL,           -- crash／manual
  signature  TEXT NOT NULL,           -- 同一種當機同一個字串（manual 固定 manual）
  detail     TEXT NOT NULL,
  received   TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS bugs_day ON bugs(day);
CREATE INDEX IF NOT EXISTS bugs_sig ON bugs(signature);
