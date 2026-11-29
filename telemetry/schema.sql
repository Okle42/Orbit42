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
