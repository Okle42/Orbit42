# Windows 第 5 批規格（從 Mac 原始碼整理，12-02，T1202141419）

行號以 win/catch-up-a405b15 當時為準；F 段四顆只在 main。Windows 目前完全沒有：統計、當機回報、downloads、triage、別家額度、晨報原生端、front.log。

## A. 匿名使用統計（Sources/Orbit42/Telemetry.swift）
- POST `https://t.okle42.com/v1/ping`（JSON），回 204 才算送到，逾時 20 秒；當機回報 `…/v1/bug`。網址只放進下載版（Mac release_dmg.sh 寫 Info.plist `OrbitTelemetryURL`；Windows：pack.ps1 `-TelemetryUrl` 寫設定檔），沒網址就不送。
- 不送：`ORBIT_TELEMETRY=0`、測試模式（Windows `OrbitApp.Test`）、沒網址。
- 匿名 id：第一次隨機 UUID 小寫，存 `%LOCALAPPDATA%\Orbit42\telemetry.json`（`enabled`、`bugs`＝沒值跟著 enabled；新欄位都要能是空值）。
- 開 App 10 分鐘後試、之後每小時看，跨日才送「上一個有開的日子」，每天最多一次，沒送到下小時再試。
- payload：`{"install_id","version","macos","arch","day","satellites":{"claude":n,"chatgpt":n,"antigravity":n},"events":{...}}`；收件端 worker.js：≤8KB、衛星 0–500、events ≤60 種 `^[a-z0-9._]{1,40}$`、0–100000；`arch` 只收 arm64／x86_64、`macos` 必填。
- 事件埋點（Mac）：card.answer.*、err.card_busy、err.card_unsure、bg.attach、bg.resume、bg.ended、err.attach。Windows 用 card.answer.win。
- 第一次告知（noticeVersion 2，開 App 6 秒後）：標題「匿名使用統計」（看過舊版的「匿名統計多收了一些東西」）；三段內文照 Mac :250-254；兩個勾選「傳送匿名使用統計」「傳送當機與錯誤回報」＋「好」。選單三項：兩個勾選＋「回報問題…」（Windows 放系統匣 Tray.cs 或球體選單）。
- **要 Keng 決定**：OS／arch 欄位（①不改收件端：`macos` 填 `win-10.0.26100`、arch 用 OSArchitecture；②收件端加 `os` 欄，要改 worker.js／schema 並用 Cloudflare token 重部署）；Windows 下載版要不要預設開。

## B. 當機與錯誤回報、回報問題…、orbit triage
- POST `/v1/bug`：A 的基本欄位＋`kind`（crash／manual）、`signature`（≤320）、`detail`（≤2100）、`day`；收件端一台一天 20 筆（429），App 端一天 10、佇列 20、一次一筆。**不附檔案**。
- Windows：UnhandledException／ThreadException／UnobservedTaskException 把例外型別＋StackTrace 前 12 層寫 `%LOCALAPPDATA%\Orbit42\crash\*.json`，下次開 App 整理送出；signature＝型別＋前 3 個 Orbit42.* 方法。去個資：家目錄→~、`C:\Users\<名字>`、email→<email>、登入名／全名→<user>。crashSince 第一次設當下。
- 回報問題兩頁：「回報問題」＋說明＋多行框（下一步／取消）→「要送出這些內容嗎？」＋版本／OS／arch／安裝編號＋去個資文字（≤1000）＋「（名字、家目錄、email 已經換掉；不會附檔案或對話內容）」（送出／取消）；結果「已送出，謝謝」「沒送出去（網路或伺服器有問題），請稍後再試」「這個版本沒有設定回報網址，沒有送出」。手動回報不看開關、算每天上限。
- orbit triage／usage：讀 `telemetry-admin.json`（url、stats_token，機密）GET `/v1/triage`、`/v1/stats`；只有要在 Windows 看統計才需要。

## C. orbit downloads（Engine/Sources/orbit/DownloadsCLI.swift:4-64）
- GET `https://api.github.com/repos/{repo}/releases?per_page=100`（預設 Okle42/Orbit42，`--repo`；Accept application/vnd.github+json、User-Agent orbit-cli）；跳過 draft；tag_name、assets[].name／download_count、published_at[:10]。
- 每次追加 `downloads.jsonl` `{"at","repo","total"}`（鍵排序），「比上次多」只跟同 repo 上一筆比（c3001f5）。
- 文字：「{repo} 下載合計 N 次（比上次 yyyy-MM-dd HH:mm UTC 多 k 次）」＋每列 tag(補10)、次數(補7)、附檔名、日期＋「（GitHub 算的是附檔下載次數，同一人重下也算；不是安裝人數）」；沒附檔「{repo} 還沒有發佈任何附檔（Release 沒有 DMG）。」；`--json` 原樣；錯誤「查不到 {repo} 的 Release（HTTP n，原因）」回 1。

## D. 別家額度（BrainQuota.swift）
- ChatGPT：`%USERPROFILE%\.codex\sessions\年\月\日\rollout-*.jsonl`（最近 2 年／2 月／7 天資料夾，最新 6 份，每份尾 256KB），找 `payload.rate_limits.primary.used_percent`＋window_minutes、resets_at、plan_type、secondary；30 秒一次。
- Antigravity：agy 衛星掛狀態列 `--settings` 把 stdin 寫 `quota/gemini.json`；Windows 要 `orbit agy-quota` 子指令＋引號跳脫；**要先實測 Windows agy 支不支援**。
- 給球體：`karaUpdate` 資料多 `brainQuota:[{name,pct?,note}]`（sphere.html 已有 renderBrainQuota），只列開著的別家衛星。Windows：OrbitEmbed 加 ExtraQuota，BoardForm.UpdateSphere 補上。

## E. 晨報（架構）
- 觸發：每分鐘看，到設定時間（personal/morning.json，預設 08:30）、今天沒念、150 分鐘內且 < 11 點、2 分鐘內有碰鍵鼠；球體「晨報」立刻念。
- 來源：行事曆（EventKit，Mac 專屬）、iMessage（Mac 專屬，Windows 拿掉）、Gmail（本機 `claude -p` 連接器，跨平台；不完整就不念信）、看板待答題（只念在線；00000000- 背景服務照念）。
- 組稿：規則稿→`claude -p --model haiku` 改口語（只送 factSheet），失敗念規則稿；存 personal/morning/yyyy-MM-dd.txt；索引 SQLite FTS5。
- 網頁介面：karaPrefs 帶 `morning:true`（Windows SphereHost 沒帶）；`window.karaMorning({text,lines,ai,id,auto})`；action morning／morningReplay／prefetch／search／openLink。
- 語音：Windows 現在 SAPI（SphereHost.cs:267-302），prefetch 可忽略。
- **要 Keng 決定**：行事曆來源（Outlook／Google 連接器／先不做）、要不要 edge-tts（文字送微軟）、要不要做個人索引。

## F. main 四顆
- **e9884e8** 進入畫面只出現一次：LoginOnce（orbit.enteredOnce、enteredBrains、decide 三種）；Windows 在 OrbitApp.Attach：進過 ⇒ login 先藏、背景 Accounts.Check，有登入 ⇒ Enter()、3 秒後 toast 掉了哪幾家；都沒登入 ⇒ ShowLogin＋`window.loginNotice`（0／1／3 秒）；舊使用者：有衛星位置檔就算進過。login.html 共用（合併 main 後才有 loginNotice）。
- **98e2bf2** front.log＋orbit front：`%LOCALAPPDATA%\Orbit42\Logs\front.log`（ORBIT_LOG_DIR），SetWinEventHook(EVENT_SYSTEM_FOREGROUND)，2 秒內有效的「原因」、1MB 輪替；AiCommands 加 front；在 BoardActions、3d、sat new 補 note。
- **9fe5562** 單檔 ‹ › 不穿透：Windows 面板是 WebView2，點擊不冒到 SatWindow，單檔時 ‹ › 已灰掉 ⇒ 多半不用改，實機點一次確認。
- **635529f** 在等不算卡住：Windows 連 `--status waiting` 都還沒有：CardReport 收 waiting（存 blocked＋waiting:true）、提示詞同 Mac、SelfReport 加 Waiting、CardRules.Column 走 BlockedColumn、BoardModel Activity 加 !IsWaiting。

## 建議順序
635529f（小）→ e9884e8（小）→ C downloads（小）→ D 額度（中，ChatGPT 先）→ 98e2bf2 front（中）→ 9fe5562 驗證（小）→ A 統計（中）→ B 回報（中）→ E 晨報（大，先做 Gmail＋待答題＋SAPI 精簡版）。
