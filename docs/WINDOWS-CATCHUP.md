# Windows 版追上 Mac（T1202124757）

起點：Windows 最後改動 `e1314c8`（11-29）；目標：Mac `main` `a405b15`（12-01），中間 54 顆（不含合併 47 顆）。
建立：2026-12-02（Hana）。

## 先講結論

Windows 版不是「落後 54 顆」這麼單純：Mac 在 11-29 以前就有、Windows 一直沒做的功能，這 54 顆是疊在它們上面改的。
要讓這 54 顆在 Windows 有對應，得先補底層：

| 底層 | Mac 有 | Windows 現況 |
|---|---|---|
| 浮動答案卡（`ask.html` 獨立浮層、拿／還鍵盤焦點） | `AskFloat.swift` | 沒有，答案卡畫在球體 `sphere.html` 裡 |
| 衛星裡的面板（3D／圖片／網頁） | `ModelWindow.swift`（SceneKit）、`WebPane`（無頭 Chrome） | 沒有 |
| 背景 session（`claude --bg`、點卡片 `claude attach`） | `Host.open`／`BgOpen` | 沒有，衛星只跑前景 ConPTY |
| 晨報（語音、Gmail／行事曆索引） | `MorningService`、`MorningBrief`、`PersonalIndex` | 沒有 |
| 匿名統計、回報問題 | `Telemetry.swift`、`BugReport.swift` | 沒有 |
| `orbit` 指令 | Swift | C# 移植（`Engine/windows/orbit`）：有 card／task／roster／captain／release／guard-push 等，沒有 sat／3d／personal／downloads／triage |

## 逐顆分類

(a)＝共用網頁／引擎，要同步到 Windows 那份；(b)＝Mac 功能，Windows 要重做；(c)＝Mac 才有意義，跳過。
「網頁已共用」＝`sphere.html`／`ask.html`／`Web/index.html` 本來就是同一份，Mac 改了 Windows 就拿到，但要 Windows 原生端接上對應的訊息才會動。

| commit | 內容 | 類 | Windows 要做的事 | 批 |
|---|---|---|---|---|
| fbb5413 | 組包 assemble_app.sh、簽章公證 DMG、orbit downloads | c＋b | DMG／簽章跳過；`orbit downloads`（GitHub 下載次數）可移植到 C# orbit | 5 |
| 45c046e | 3D 開在發起那顆衛星的上半面板 | b | 衛星面板（底層） | 3 |
| 2aa1ae8 | 下載版不帶本機路徑 | c | Windows 有自己的 pack.ps1；另查 .pdb／路徑 | — |
| 76b3c8f | 匿名使用統計（預設開、第一次告知、選單可關） | b | C# 版 Telemetry（同一個 Worker、同欄位） | 5 |
| c367ef0 | 拖檔案到 3D 面板貼路徑、drop.log | b | 跟面板一起做 | 3 |
| c3001f5 | orbit downloads 比較修正 | b | 跟 downloads 一起 | 5 |
| 3649f67 | 衛星網頁載入中切深淺色，載好再對一次 | a＋b | `Web/index.html` 已共用；Windows `ready` 時補送 `orbitTheme` | 1 |
| c79f550 | Antigravity／ChatGPT 額度上球體額度卡 | a＋b | `sphere.html` 已共用；Windows 衛星目前只有 Claude（新衛星選單只列登入過的）⇒ 等 Windows 支援別家才有意義 | 5 |
| 1ccd491 | 舊「Gemini 1」開回改叫「Antigravity 1」 | b | Windows 沒有 Gemini 衛星紀錄 ⇒ 不需要 | — |
| fbd24ba | 統計部署到 t.okle42.com | a | 跟統計一起（網址共用） | 5 |
| 6e10935／9d95137／ee468b1 | README 截圖 | c | 跳過 | — |
| 4586c8d／2a51ffc | 下載版路徑、strip 符號 | c | 跳過 | — |
| 2092b2a | 額度卡＋`orbit sat new` 讓 AI 開衛星＋Antigravity 卡住誤判 | b | `orbit sat new`（C# orbit 寫請求、Windows App 接請求開衛星） | 1 |
| 422d71a／42b1f7e／7690c51 | 答案卡左右換題、↑↓ Enter | a | `ask.html` 已共用；Windows 要有浮動答案卡才用得到 | 2 |
| 9263fd6 | 手機答案卡左右滑 | a | `sphere.html` 已共用（手機版），Windows 不用動 | — |
| c0d3bb8／e334bd1 | 點空白收起／全部叫回的規則 | b | Windows 有點空白收起嗎要查；有就照 Mac 規則改 | 1 |
| 947e464／c1a4466／50efa01／f775214 | 3D 透視、爆炸、中鍵平移、右鍵選單、窄時「⋯」 | b | 3D 面板（WebView2＋three.js，STL／OBJ／GLB；STEP 要轉檔） | 3 |
| 314d104 | 測試實例存活上限 | b | Windows TestHooks 加 `ORBIT_TEST_MAX_SEC` | 1 |
| 0b91c47／3d34ca4 | 點背景 session 先看活不活、接回自己 | b | 要先有背景 session（Windows 版 Claude Code 的 `--bg`／`attach` 要先實測能不能用） | 4 |
| a078720／5202d35／d7c8e77 | 答案卡拿鍵盤、連答、還焦點 | a＋b | `ask.html` 已共用；Windows 浮動答案卡要做拿／還焦點 | 2 |
| 929c0c9 | 當機與錯誤回報、選單「回報問題…」、orbit triage | b | 跟統計一起 | 5 |
| 401e2e7 | 放行後撤掉所有卡上同一張單的選項；重按回「已放行過」 | b | C# orbit `release`＋卡片 | 1 |
| 165b9d8／8b844dd | 圖片面板置中、拖曳、縮放、‹ › | b | 跟面板一起 | 3 |
| 5c2f666 | orbit3d `--replace`／`--close`、選單帶修改時間 | b | C# orbit `3d` 子指令＋面板 | 3 |
| 41c38a1 | 守則 ctx 門檻讀實際設定 | b | C# orbit 守則字樣 | 1 |
| 4e52d19 | 答案卡檔名標「已有新版」 | a＋b | `ask.html` 已共用；Windows 原生端算 NewerFile | 2 |
| b962305／71f58a0／4017823／20058d1 | 晨報只念在線、服務照念、預先合成、不念已刪信 | b | 晨報整套（語音、個人索引） | 5 |
| 3d34ca4 | 點卡接回自己 | b | 同 0b91c47 | 4 |
| d747dee／780478f | 秘書用 `orbit sat new` 開組員；sat 只限秘書 | b | C# orbit 守則字樣＋`sat` 只放行秘書（讀不到身分要擋） | 1 |
| a405b15 | 3D 面板 ‹ › 不穿透到別顆 | b | Windows 子視窗是真的 HWND 控制項，沒有「浮起長外框」這個問題；面板做好時一起驗 | 3 |

## 分批

1. **引擎與 orbit 指令（C#）**：sat 只限秘書＋`orbit sat new`、放行後撤題、守則字樣與 ctx 門檻、測試實例存活上限、網頁載好再套深淺色、點空白規則。Mac 上 dotnet 測試＋Surface 跑 orbit.exe。
2. **浮動答案卡**：Windows 版 AskFloat（WebView2 浮層載 `ask.html`、← → ↑ ↓ 數字 Enter、答完還焦點、檔名標新版）。
3. **衛星面板**：3D（WebView2＋three.js：等角／前右上、線框、透視、爆炸、‹ ›、⋯）、圖片（置中、拖曳、縮放）、`orbit 3d`、拖檔貼路徑。STEP 檔要另外決定怎麼轉（Mac 靠 FreeCAD／OCCT）。
4. **背景 session**：先在 Surface 實測 Windows 版 Claude Code 有沒有 `--bg`／`attach`／`agents`；有才做點卡片接上、接回。
5. **晨報、匿名統計、回報問題、downloads、別家額度**。

每批做完：Mac 上 `dotnet test`＋`swift test`（共用網頁有動時），再到 Surface 用 pack.ps1 打包安裝、實際點過一次，結果寫在本檔下面。

## 第二輪：追 Mac 12-03 之後（T1210011003，12-10，Fiona2，分支 `T1210011003-win-catchup`）

範圍：`git log --no-merges --since=2026-12-03 -- Sources Engine`，37 個 commit（到 d175951）。
分類同上：(a)＝共用（網頁、引擎）或本來就是 Windows 的改動，已同步；(b)＝Mac 功能，這輪在 Windows 重做；(c)＝只有 Mac 有意義，跳過。

| commit | 內容 | 類 | Windows 這輪做了什麼／為什麼不用做 |
|---|---|---|---|
| d175951 | 放行等真的跑了才用掉；放行！全部跳過 ack 過與過時的單 | a | 同一個 commit 已改 C#（Consume 只記 Tried、PostToolUse 的 orbit title 標 Used）；Windows 沒有「放行！全部」 |
| add5f62 | Windows 拆 3D 辦公室、只留球體 | a | 本來就是 Windows 的改動 |
| 2e954e5 | push 守門：看不出 repo 一律擋，跟控制流程、拆 bash -c／eval、包裝寫法直接擋 | b | ✓ `PushGuard.Calls`／`Opaque`／`ResolveAlias`；測試 `PushGuardRepoTests` |
| aaecc2e | 對話窗格不再卡在「送出中⋯」 | a | 同一個 commit 已改 Windows（talk.js、BoardActions） |
| c22500d | 部署指令納入擋單 | a＋b | 規則已在 C#；「帶 --help／--dry-run 不擋」跟 bfadc3e 一起做 |
| 02fd967／8c00d8d | build_app／restart_app 判斷要不要重開 | c | Mac 打包腳本；Windows 用 pack.ps1 |
| 65f9a40 | 答案卡少重複問 | b（部分） | ✓ `AskDedup`：換句話重發沿用 askId、組員卡與秘書卡同一張單只問一處；跳過：撤了又問沿用編號、`--keep-asks`（Windows 一張卡一題，沒有待答佇列） |
| bfadc3e | 放行閘門少擋無害的（--help、唯讀子指令、刪自己剛建的檔） | b | ✓ `HarmlessGate`；`orbit <內部指令> --help` 只印用法；測試 `HarmlessGateTests` |
| 57398d7 | 秘書每輪收派工單新消息；提到組員但有沒看過的紀錄就擋 | b | ✓ `TaskNews`（title／card／tasks 三處）；派工單加 `log`，存檔保留 Mac 的 `notes` |
| 5ce8b1c | `orbit sat new claude --cwd` 開前先標信任 | b | ✓ 指定資料夾也標；`ClaudeTrust.Ensure` 補家目錄不標、備份留 5 份、換檔前再讀、讀回確認沒少鍵 |
| 97f8aa1 | 下載版帶 orbit-web、單獨簽章 | c | Mac 簽章；Windows 的 Web 跟著 Orbit42.exe 一起裝 |
| 45b5f40 | 選單「移除 Orbit42 的 Claude hook…」 | b | ✓ 系統匣選單：先確認、先備份、只拿 Orbit42 的條目、不動狀態列；記 `hooks-removed-by-user`，更新不再加回（`--install-hooks` 或解除安裝清掉）；測試 `HookRemoveTests` |
| 873e39f／ef5b857／0879cfb | 下載版第一次開就裝 orbit 指令與 hook | a | Windows 安裝程式（Package.Install）本來就裝 orbit.exe＋hook，寫入前先備份 |
| 0ea1e7b | 自帶 Claude 狀態列 | a | Windows 安裝時設 `orbit statusline`（有自己的就串接），已有 |
| 71bea69 | Intel 沒有 P-core 頻率就不顯示 | c | Mac 的 powermetrics 讀數 |
| dceaf27 | 輔助使用權限只問一次 | c | macOS 權限 |
| 17fae98 | 球體看不到就停畫、舊機器降幀 | a＋b | 停畫已有（看不到就藏 WebView）；✓ 這輪補降幀：邏輯處理器 4 個以下或 `ORBIT_LOW_GPU=1` 送 `orbitPaint({low})`，視窗不在前面送 `active:false` |
| 9329c9a／9c22b74／efc3989／147ad3d | 風扇守門員（SMAppService、SMC 核對） | c | Windows 不能調風扇，有自己的溫度守門員服務 |
| 75a37c6 | 語音合成 Int16 → Float32（Intel 閃退） | c | AVAudioEngine；Windows 用 System.Speech／edge-tts |
| 1d1cbcc | cool42 第三階段：`orbit cool`、內建 MCP | b（唯讀） | ✓ `orbit cool` status／check／wait／top／doctor、`orbit cool mcp`（7 個工具，`cool42_set_fan` 回「Windows 不能調風扇」）；MCP 要手動 `claude mcp add`（Mac 也是）；測試 `CoolCliTests` |
| ad668c1 | 刻度標籤 paint-order | a | sphere.html 共用，已同步 |
| e27a176／a8ee671／1fe193d／d6b68eb／cbee0c7／54aef5a | Windows 溫度守門員、cool42 讀數、Grok 衛星 | a | 本來就是 Windows 的改動 |
| 75feee9 | cool42 第一階段：Mac 讀溫度風扇 | c | Mac SMC；Windows 有 WinCool |
| 79ebb0c | 衛星上半面板開 Markdown／純文字／CSV | b | ✓ `DocText`（UTF-8／UTF-16／Big5／Latin-1、8 MB 上限）＋pane.html 用同一頁 md.html；md.html 的 CSP 加 `'self'`（WebView2 從 https 虛擬主機載入） |
| 7b84472 | 放行後撤題擴大（題目或選項提到單號也撤；回話點名單號） | b | ✓ `ReleaseWithdraw`；測試 `ReleaseWithdrawMoreTests` |
| 6af2c4f | 查安裝／跑安裝／開衛星帶平常終端機的 PATH | b | ✓ `ShellPath`：每次從登錄檔重讀 Machine＋User 的 Path，補常見安裝位置；衛星 ConPTY、查安裝、找 claude、CAD 轉檔都用 |

順手修：`windows/Orbit42.Win` 開發編譯 4 個 CS0433（View3DRequest／BrainQuota 兩份）——Engine.Win 對 orbit 專案的參考加 `PrivateAssets="all"`；打包（PackOrbit）本來就不受影響。

還沒在 Surface 實測：以上都是 Mac 上 `dotnet build -p:EnableWindowsTargeting=true`＋`dotnet test`。要實機點過的：移除 hook 選單、文件面板、裝好 claude 後不重開 App 就開得了衛星、`orbit cool mcp`（NativeAOT 發佈）。

## 交接（接手的人從這裡開始）

> **12-02 晚 T1202175425（Zack，分支 `win/batch5-rest`，已 rebase 到 main b19cea7）**：「另開一件」那串做到只剩 **E 晨報**。
> - ✓ D 別家額度、✓ 98e2bf2 front.log＋`orbit front`、✓ 9fe5562（Windows 不用改）、✓ A 匿名統計、✓ B 當機回報＋回報問題…、✓ ⑤ 3d34ca4、✓ ⑥ 第 3 批剩下 6 項。實測見「第 5 批（T1202175425）」一節。
> - ✓ **E 晨報精簡版**（Keng 12-02 晚：「行事曆用 Google 的，然後語音改掉傳給微軟沒關係」）：Google 日曆（claude -p 只放行 `mcp__claude_ai_Google_Calendar__list_events`）＋Gmail＋看板待答題，haiku 改口語；聲音加微軟神經語音（edge-tts，用到才裝）。
>   **還差一步**：Keng 的 Claude 帳號還沒連 Google 日曆連接器（Surface `claude mcp list` 只有 Gmail／Drive），連好之前晨報照實念「行事曆沒接上」；連好後要再實測一次（工具名是照 Google 官方 Calendar MCP 推的，沒實際叫過）。
> - 追 main 新 commit：d84138d Grok 衛星（Windows 球體「＋ 新衛星」多一個灰色 Grok，「還沒登入」，點了開帳號頁、Grok 那列寫「即將推出」——跟 ChatGPT／Antigravity 沒裝時一樣，合理）；
>   b19cea7 名卡 `sat:` 一律列出——Windows 目前不產生 `sat:` 名卡（別家衛星沒有戰情名卡），這條在 Windows 沒有作用，不用改。
> - 沒實測：Antigravity 衛星的 `orbit agy-quota`（Surface 沒裝 agy）、系統匣「回報問題…」實際送出（沒有收件網址，只測到排進 bugQueue）。

> **12-02 Keng 改決定：已做好的部分先併進 main 裝上，剩下的另開一件。** 這個分支到此為止交秘書併；
> 「另開一件」的範圍＝下面「下一步照順序」那串（D 別家額度、front.log、9fe5562 驗證、A 統計、B 當機回報、E 晨報、⑤ 3d34ca4、⑥ 第 3 批剩下），從 main 開新分支接著做。

- 分支 `win/catch-up-a405b15`，**12-02 晚已 rebase 到 main 0959f8c**（沒衝突），在 worktree `~/github-repos/Orbit42/.claude/worktrees/fix-card-satellite-session`（沒 push；新 context 用 EnterWorktree path 進來接著做）。
- 第 1～4 批完成並在 Surface 實測（見下各節）。第 5 批進行中（規格 `docs/WINDOWS-BATCH5-SPEC.md`）：
  - ✓ 635529f＋waiting（c08dd3a）、✓ orbit downloads（2afa56b）、✓ 網頁面板（待追⑥的一項）。
  - ✓ e9884e8 進入畫面只出現一次（b5a7c94）：Surface 17:19 重裝後 orbit.log「startup entry → Enter」，直接進球體、Pane3D 接回 ✓（「都沒登入 ⇒ 出進入畫面＋說明」那條沒實測，要登出 claude 才測得到，沒動 Keng 的帳號）。
  - **Keng 12-02 決定（統計 OS／arch）**：不改伺服器；Windows 版本填進 `macos` 欄（例如 `win-10.0.26100`），`arch` 照實填 arm64／x86_64（用 RuntimeInformation.OSArchitecture，不要看 ProcessArchitecture）。
  - Hana 12-02 17:25 前後 context 收尾，第 5 批從 D 別家額度接著做。
  - **下一步照順序**：D 別家額度（ChatGPT 讀 `.codex\sessions`；Surface 沒裝 codex／agy，只能單元測試）→ 98e2bf2 front.log＋orbit front
    → 9fe5562 實機點一次確認 → A 匿名統計（OS／arch 已定，見上）→ B 當機回報＋回報問題… → E 晨報精簡版（Gmail＋待答題＋SAPI；行事曆／語音要 Keng 選）
    → ⑤ 3d34ca4 → ⑥ 第 3 批剩下（爆炸圖、「⋯」收合、點選零件、自動重載、重開開回面板、獨立 3D 視窗）→ Surface 全套實測 → 交總件。
  - Mac 端共用網頁有動（ask.html 的 2 秒 blur 寬限、Web/pane.html 新檔、three.js loaders 新檔），交總件前要跑一次 `swift test`。
- Keng 12-02 決定：5 批全部做完再一次併；收尾時 rebase 到當時最新 main、補追新 commit、Surface 全套實測一次再交總件。
- Keng 12-02（秘書轉）：「照順序一路做到第 5 批，我不用盯」⇒ 批與批之間不再問下一步；只有要裝新軟體、要花錢、要動他的檔案才在卡片問。最後 rebase 到最新 main（12-02 晚是 0959f8c）、Surface 全套實測後交總件。
- 第 5 批規格：`docs/WINDOWS-BATCH5-SPEC.md`（含要 Keng 決定的：統計的 OS／arch 欄位、晨報行事曆與語音）。
- **第 5 批收尾時一起追的 Mac main 新 commit**（秘書 12-02 交代，不插單）：
  ① e9884e8 進入畫面只在第一次出現（Web/login.html 加 `window.loginNotice`、`orbit.enteredOnce` 記號；細節看 commit）
  ② 98e2bf2 搶前景紀錄 front.log＋`orbit front`
  ③ 9fe5562 單檔 ‹ › 不穿透（對照 Windows 面板：只有一張時 ‹ › 灰掉）
  ④ 635529f 在等不算卡住
  ⑤ 3d34ca4（第 4 批剩下的，秘書 12-02 交代別漏）：attach 裡按 ← 進 agent view 看了別人，點自己的卡要在同一顆重新接回自己（Windows 要讀 attach 程序的命令列／畫面判斷它在看誰）
  ⑥ 第 3 批剩下的（Keng 要全部追上）：~~網頁面板~~（cf72c26／80c7b26 完成：Surface 17:12 `orbit 3d https://example.com` 開在 Pane3D 的網頁面板、標題列「3D」「網頁」兩顆鈕切換 ✓）、爆炸圖、窄時「⋯」收合、點選零件、檔案改了自動重載、重開 App 開回面板、沒衛星時獨立 3D 視窗
- Mac 上跑 C# 測試：`cd Engine/windows/tests/Orbit42.Engine.Tests && DOTNET_ROLL_FORWARD=Major dotnet test`（Mac 只有 .NET 9／10，測試專案是 net8.0）。
  Win App（WinForms／WebView2）Mac 上編不了，要到 Surface 編。
- 同步到 Surface：`git archive --format=zip -o <暫存>/catchup.zip HEAD windows Engine/windows Web` → `scp` 到 Surface 的 `%TEMP%` → 解到 `C:\Users\An Kang\orbit-catchup`（已存在；改單檔可直接 scp 覆蓋）。
  scp 前後各算一次 SHA-256 對照。
- Surface 上編譯（不安裝、不動螢幕）：`pwsh -NoProfile -File windows\pack.ps1 -NoInstall`。安裝實測：同一支不帶 -NoInstall，要放在彈到桌面的排程視窗裡跑（見 feedback_遠端操作要在對方螢幕可見）。
- Keng 的 SID：`S-1-5-21-2211063637-1876050913-1992100990-1001`。截圖要 `SetProcessDpiAwarenessContext(-4)`，不然 150% 縮放只截到左上角；螢幕 2256×1504。
- 遠端 PowerShell 有中文輸出：腳本開頭 `[Console]::OutputEncoding = [Text.Encoding]::UTF8`，用 `-EncodedCommand`（UTF-16LE base64）送。
- 第 3、4 批的先查結果在「第 2 批」那節最後（STEP 轉檔三條路、Windows Claude Code 有 --bg／attach／agents）。
- Surface 測試工具（Hana 12-02 版，腳本在 Mac 的 job 暫存、Surface `%TEMP%\orbit-agent`）：`start.ps1 -Demo 0|1 -Mode install|resident` 開排程跑 `agent.ps1`（桌面看得到的視窗安裝、帶 ORBIT_DEBUG／DevTools 9229 開 Orbit42，之後縮小常駐，讀 cmd.txt：`click x,y`／`keys 十六進位VK`／`wait ms`／`shot 名`／`fg`／`quit`）。
  cmd.txt 刪不掉會重做 ⇒ 只處理比上次新的（LastWriteTime）。ssh 要帶 `-o ConnectTimeout=10 -o ServerAliveInterval=5`，不然偶爾卡住不回。
  讀衛星終端機文字：DevTools `Runtime.evaluate` `window.orbitScreen(window.orbitTest.active())`；**Surface 的輸入法是注音**：按 z 打出「ㄈ」而且先停在組字（只在 xterm 的 `.xterm-helper-textarea` 裡、終端機緩衝區看不到），驗按鍵要讀那個 textarea 的 value。
  測完用 `normal.ps1`（quit.request 正常結束、不帶偵錯開回來）並刪排程 Orbit42Hana。

## 實測紀錄

### cool42 讀數（12-03，Zack，T1203190503，分支 win/cool42）

- 詳細見 `docs/cool42-windows.md`。Surface Laptop 2 實測（測試版 cool1.zip，SHA-256 a847df4c…）：`%LOCALAPPDATA%\Orbit42\cool\state.json` 每 5 秒更新，
  `cpuPercent` 95、`cpuMHz` 1852、`perfLimit` 88、前三名 msedgewebview2／OpenConsole／claude；溫度、風扇讀不到（這台沒有 ACPI 熱區、沒有風扇裝置）。
- 球體散熱卡：「機器溫度 · 讀不到」「風扇 · 讀不到」（滑鼠提示寫原因）、「CPU 45% · 2.0GHz｜上限 88%」、吃 CPU 前三名 ✓。
  Keng 在 Surface 上本來就把散熱卡關著（`sphere.hide.orbit`）：拍照時暫時打開、拍完放回，沒改他的設定。
- 沒測：LibreHardwareMonitor 的 WMI（Surface 沒裝）、有 ACPI 熱區的機器。

### Grok 衛星（12-03，Zack，分支 win/grok，追 Mac d84138d）

- 做了：Brain.Grok（`grok --always-approve`，`%USERPROFILE%\.grok\bin\grok.exe` 在就用完整路徑——PowerShell 安裝程式改的是使用者 PATH，Orbit42 自己的 PATH 要重開才有）；
  帳號頁可裝（`irm https://x.ai/cli/install.ps1 | iex`）、可登入（`grok login`）、已登入＝`~\.grok\auth.json` 或 `XAI_API_KEY`；
  重開接回（`grok --always-approve -r <id>`；對話 id 掃 `~\.grok\sessions\*\*\summary.json` 比 `info.cwd`＋`created_at`，不自己算資料夾編碼）；額度卡照實寫不支援；`orbit sat new grok`（也認 xai）。
- Surface 實測（12-03 05:43，測試版 grok2.zip）：帳號頁 Grok 那列出現「安裝」，按下去在小終端機跑官方安裝程式 ⇒ `grok 1.0.98 (11c359439e88)` 裝在 `C:\Users\An Kang\.grok\bin`，帳號頁變「登入」✓。
- **沒實測**（Keng 12-03 選「先不登入，沒實測的照實寫，直接交件」）：登入、開 Grok 衛星、問答、重開接回（Windows 上 sessions 資料夾長怎樣沒看過）、衛星狀態（Mac 看 events.jsonl，Windows 沒做）。

### 第 5 批（T1202175425，12-02 晚，Zack，Surface）

- **D 別家額度**：單元測試（BrainQuotaTests）；Surface 沒裝 codex／agy，`ORBIT_TEST_QUOTA=1` 時球體額度卡列出兩家 ✓。
- **front.log**：前景切換寫 `Logs\front.log`（inside／app 都有記，orbit 3d 的原因有掛上）；`orbit front --last 5` 讀得回來 ✓。
- **9fe5562**：DevTools 看面板只有一張時 ‹ › 兩顆都 disabled（opacity .35）、選單 1 項 ⇒ 本來就不穿透，Windows 不用改。
- **A 統計／B 當機**：第一次告知跳出（150% 縮放字樣完整，對話框改自動排版後）、`telemetry.json` noticeV=2、衛星計數對；假當機檔被整理進 bugQueue（沒網址不送）✓。
- **⑤ 3d34ca4**：Windows 沒有 exec——`claude attach <job>` 按 ← 會在底下多開子程序 `claude.exe agents`，在 agent view 點進別人程序樹不變。
  實測：Alex 衛星按 ← 選 Ivan（畫面變 Ivan）→ 再點 Alex 的卡 ⇒ attach.log「Alex（job 65e28f82）的衛星跳到別的畫面（claude agents） ⇒ 重新接回」，
  程序樹剩 `attach 65e28f82`、畫面回到 Alex ✓。沒漂走時點卡照舊「已經接著，叫出來」✓。
- **⑥ 第 3 批剩下**（parts.obj 4 個方塊＋shell_v1／v2.stl）：
  爆炸圖（4 塊往外推、再按收回位置 0）✓；點一下選零件（中心塊亮綠、資訊行「中心塊   20 × 20 × 20」、點空白還原）✓；
  窄時（工具列 470px）只留「爆炸圖」、其他收進「⋯」，「⋯」打開＝右鍵選單 ✓；
  自動重載（watch.stl 換成壞檔 ⇒ 留上一版加「（檔案更新了但讀不了，先顯示上一版）」；換回好檔 ⇒ 重載、註記消失；orbit.log「pane reload」）✓；
  重開 App 開回面板（restore.json 存 `3d`／`3dCur`／`3dShown`，重開後 2.5 秒「pane restore … 2 個」、停在原本那張）✓；
  一顆衛星都沒有時 `orbit 3d` ⇒ 獨立視窗「Orbit42 · 3D」✓（標題列是 Windows 預設淺色，沒改成深色）。
- **E 晨報**（br9，20:00 前後）：球體送 `morning` ⇒ agent.log「行事曆 ok=False（沒接上）」「信箱 ok=True n=2」「組好了 ai=True 83 字」，全程約 35 秒；
  稿子存 `personal\morning\2026-12-02.txt`、抓到的信存 `personal\docs.json`（給搜尋）；稿子照實說「行事曆目前沒接上」✓。
  聲音選單一開始只有 SAPI Hanhan＋「安裝微軟神經語音⋯」；選了 ⇒ `pip install --user edge-tts` 26 秒裝好、自動換曉臻 ✓；
  karaSay 一句 ⇒ 合成 mp3（19.5KB）、MCI 播放，karaVoice start → word ×19（0.25 秒一次，照播放進度出字）→ end，約 4.8 秒 ✓。
  沒測：08:30 自動念（要等明天早上）、搜尋（要先有資料）、Google 日曆（連接器還沒連）。

### 第 4 批（12-02，完成）：背景 session（Keng 選「接著做第 4 批」）

先查：Surface 的 Claude Code 2.1.334 有 `--bg`／`attach`／`agents`／`logs`／`stop`；`claude --bg` 印 job id（session id 前 8 碼），
`~/.claude/sessions/<pid>.json` 有 `"kind":"bg"`、`"jobId"`；看板本來就會列出 bg session，點了只說「這是背景 session，沒有視窗；用 claude attach 打開」。

做了（f68cfeb、2cf1762）：
- 引擎：SessionRecord／BoardCard 帶 `JobId`，點卡片的 SessionRef 帶過去。
- Win App（`OrbitApp.Bg.cs`，照 Mac 0b91c47 的 BgOpen）：點 bg 卡片 ⇒ 已經接著就叫出那顆；活著 ⇒ 開衛星 `bg-<job>` 跑 `claude attach <job>`；
  結束了有對話紀錄 ⇒ `--resume` 接回（跟重開衛星同一條路）；都沒有 ⇒ 球體說「這個 session 已經結束了」。attach 8 秒內就結束 ⇒ 收掉、不留空衛星。每一下寫 `%LOCALAPPDATA%\Orbit42\attach.log`。
- attach 的衛星：關閉對話框改說「只收掉這個檢視（claude attach），背景 session 照跑」；重開 App 不記（不然會變成第二個同一段對話）。
- 存活判斷：查詢被拒（系統管理員權限開的）算活著（2cf1762）。

Surface 實測（16:50～17:01）：

| # | 實測 | 結果 |
|---|---|---|
| 1 | 從 ssh 開的背景 session（ed74ddef），點卡片 | ✗ 判成已結束、開了 `--resume` 前景（同一段對話兩份）⇒ 原因：**ssh 是 High Mandatory Level（系統管理員）**，Orbit42 一般權限查不到那個程序；已關掉那顆、`claude stop ed74ddef`，修 2cf1762 |
| 2 | 改用桌面一般權限的排程開背景 session（9b119c09，名字 Ivan），點戰情列 Ivan | attach.log「→ Attach」，開衛星 `claude attach 9b119c09`，畫面是那段對話、底下「← for agents」✓ |
| 3 | 再點一次 | 「已經接著，叫出來」，沒有多開 ✓ |
| 4 | 綠燈關掉 | 對話框「只收掉這個檢視…背景 session 照跑」；關掉後 `claude agents` 仍有 9b119c09、pid 19468 還在 ✓ |
| 5 | 再點卡片 | 重新 attach（新 pid 18604）✓ |
| 6 | 重開 App 的清單 | restore.json 只有 Pane3D，attach 的沒記 ✓ |

沒測／沒做：attach 一下就斷掉（不好造）；已結束有紀錄 ⇒ 接回（結束的 session 不會在看板上，點不到）；
Mac 3d34ca4「attach 裡按 ← 進 agent view 看了別人，再點自己的卡要接回自己」——Windows 要讀 attach 程序的命令列／畫面才知道它在看誰，還沒做。
測完：Ivan 衛星已關、`claude stop 9b119c09`；Orbit42 一般模式、停在登入畫面。
**測試注意：要測背景 session 一定用桌面一般權限開（排程 Interactive），不要從 ssh 開。**

### 第 3 批（12-02，大部分完成）：衛星 3D／看圖面板

規格：`docs/WINDOWS-3D-SPEC.md`（從 Mac 原始碼整理）。Keng 12-02：STEP 照 Mac 用 FreeCAD 轉，**用到才提示安裝**；之後又選「照 Mac 規格一次做完再到 Surface 實測」。

做了（6eb84c4、5c52168、2731f29、afba6fd）：
- `orbit 3d`（C#）：`[--replace] <檔|網址>…`、`--close <檔|all>`，模式沿用到下一個旗標；寫 `%LOCALAPPDATA%\Orbit42\view-requests\*.json`（App 每秒拿走，60 秒過期）；有 CLAUDE_JOB_DIR 就不看 ORBIT_SAT；輸出字樣同 Mac。
  ViewFiles 系列判斷（regex 照抄）、選單標籤；AI 指令白名單、開場說明加 3d。View3DTests 14 項全過（Mac dotnet test 412 項過 411，失敗的 IncrementalCwds 在 main 本來就失敗）。
- 衛星啟動帶 `ORBIT_SAT=<衛星 id>`。選衛星：sat 認得 → 它；都空 → 最上面那顆；job（背景 session）Windows 還沒有，對不到就退到最上面那顆。
- 面板 `Web/pane.html`（WebView2、three.js r170）：STL／OBJ／PLY／GLB／GLTF 直接讀、CAD 轉 o42m 後讀；正交鏡頭、等角／前／右／上（向量照 Mac）、左拖旋轉、中鍵平移、滾輪縮放、線框、透視、右鍵選單；
  資訊行「X × Y × Z 單位   N 個零件   M 面」；看圖（等比置中 ×0.998、拖曳、以游標縮放、雙擊回置中）；history ‹ › ← → 頭尾循環、只有一張灰掉、選單「檔名　時間」；錯誤與封閉格式字樣同 Mac。
- SatWindow：窄（< 900 點）上面板下終端機、寬左右排，佔 55%，6 點分隔線可拖（0.25–0.75）；標題列右邊「面板」鈕收起／叫回（Mac 是球上的小衛星）。
- 檔案供應：`https://file.orbit42.invalid/<資料夾代號>/<檔名>?t=<修改時間>`（只供應 history 裡的檔所在資料夾和轉檔快取，路徑不准跳出資料夾）。
- FreeCAD：找 `ORBIT_FREECAD`／`Program Files\FreeCAD*\bin\freecadcmd.exe`／使用者安裝／PATH；`convert\cad_to_mesh.py` 打包進 App；O42_IN／O42_OUT、180 秒逾時、FNV 快取 `%LOCALAPPDATA%\Orbit42\models`、錯誤字樣同 Mac。
  沒裝 ⇒「這種檔案要靠 FreeCAD 轉檔，這台電腦沒裝」＋「安裝 FreeCAD」鈕（開小終端機跑 `winget install --id FreeCAD.FreeCAD -e`，之後每 5 秒重找，裝好自動轉）。
- 拖檔到衛星視窗框：第一個面板收得下的檔在面板開，其他照舊貼路徑；寫 `%LOCALAPPDATA%\Orbit42\drop.log`。
- 順手修（afba6fd）：停在登入畫面就被關掉，會把上次的衛星清單存成 0 顆、下次全部接不回（今天 Claude 1、SatTest、AskTest 就是這樣沒接回）⇒ 還沒接回過就不覆寫。

Surface 實測（16:00 前後，測試衛星 Pane3D）：

| # | 實測 | 結果 |
|---|---|---|
| 1 | ssh 跑 `orbit.exe 3d shell_v1.stl login.png plate_v1.step` | 「已送出開啟（3 個）」，開在最上面那顆的上半面板 ✓ |
| 2 | STEP（Surface 沒 FreeCAD） | 沒裝提示＋安裝鈕 ✓（沒按，沒替 Keng 裝） |
| 3 | 點 ‹ | 換到 login.png，置中，「1400 × 933   PNG」✓ |
| 4 | 接著按鍵盤 ← | 換到 STL，「126.0 × 73.5 × 42 （檔案單位）   1 個零件   108 面」✓；← 沒進終端機 ✓ |
| 5 | `--replace shell_v2.stl` | 「同一系列的舊版先關掉」，選單剩 login／plate_v1／shell_v2 ✓ |
| 6 | 標題列「面板」鈕 | 收起 ✓、再按叫回 ✓ |
| 7 | 放大衛星（寬 ≥ 900 點） | 改左終端機右面板、中間分隔線 ✓ |
| 8 | `--close all` | 面板和「面板」鈕一起收掉 ✓ |
| 9 | 衛星裡的 Claude 自己跑 `orbit 3d`（答案卡打進去） | 請求帶 `sat=4b2887a8`（ORBIT_SAT 有進去），開在它自己這顆 ✓ |
| 10 | 停在登入畫面時關掉（afba6fd） | log「上次的清單留著」、restore.json 仍有 Pane3D ✓ |
| 11 | Keng 選「現在就裝 FreeCAD」：面板按「安裝 FreeCAD」 | 開小終端機跑 winget，FreeCAD 1.1.4（495 MB）裝到 `%LOCALAPPDATA%\Programs\FreeCAD 1.1`（使用者安裝、沒跳 UAC）✓ |
| 12 | 裝好後面板還寫「沒裝」 | ✗ bug：第一次重找時還沒裝好，「沒找到」被記住 ⇒ 3aa1d6a 每次重找前先忘掉（重裝後 App 一開就找得到；重找這條路本身沒再實測） |
| 13 | 重裝 3aa1d6a 後 `orbit 3d plate_v1.step` | 16:36:27 `cad convert plate_v1.step → ok`（快取 64e96cc19ee718db.o42m 20957 位元組），面板「80 × 50 × 50 mm   2 個零件   512 面」，底板＋圓柱 ✓ |

Mac 無頭 Chrome 另外看過：o42m（FreeCAD 轉出的 78 零件機架）、淺色主題看圖都正確。

還沒做／沒測：拖檔（模擬不了從檔案總管拖）；分隔線拖曳；網頁面板（kind=web 目前略過、log 一行）；
爆炸圖、窄時「⋯」收合（600 點寬時「開啟⋯」會被擠掉）、點選零件、檔案改了自動重載、重開 App 開回面板、沒有衛星時開獨立 3D 視窗。
留在 Surface：測試衛星 Pane3D（~\Orbit42）；測試素材 `%TEMP%\orbit-agent\3d`；Orbit42 一般模式、停在登入畫面。

### 插單：衛星卡在「信任這個資料夾？」（12-02，Keng 選 A）

- 不是輸入 bug：Surface 上在 Claude 1 衛星按 ↓，選取從 No 移到 Yes（再按 ↑ 移回去，沒按 Enter）。
- 原因：Windows 新衛星預設開在家目錄，Claude Code 對家目錄每次都問（「Yes lasts for this session only」），不能事先信任。
- 修法（b0e3d7e）：沒指定資料夾的新衛星改開在 `%USERPROFILE%\Orbit42`，開之前在 `.claude.json` 替這一個資料夾寫 `hasTrustDialogAccepted: true`（`ClaudeTrust.cs`：只動那一鍵、要寫才備份、寫完讀回）。`orbit sat new --cwd` 指定的資料夾照舊會問。
- Surface 實測：`orbit.exe sat new claude --name TrustTest`（不帶 --cwd）→ 直接進 Claude Code（沒有信任提示），看板認得；備份 `.claude.json.orbit42-bak-20261202-133531`（200050 位元組，同原檔），讀回 trust=True。
  畫面上接著是 Claude Code 新版的一次性公告（Autocompact 400k），不是信任提示，沒替 Keng 選。

### 第 2 批（進行中）：答案卡浮層

- 40a9fc5、62efac9：AskFloatHost（載同一份 ask.html、浮在衛星上面）、自報的題帶穩定 askId（Windows 沒有待答佇列）、登入畫面開著時先藏、`ORBIT_BOARD_DEMO=1` 示範資料開關。
- Surface 用示範資料實測過的：卡片置中顯示「需要你」題、浮在兩顆衛星上面 ✓；點 ‹ › 換題 ✓；縮成羅盤在右下角、用 Region 裁成圓形（沒有方形底）✓；從羅盤點開展開 ✓；登入畫面開著時不顯示 ✓。
- 鍵盤（12-02 14:00 前後，DevTools 實測）：
  - ✓ **點卡片裡（‹ › 或卡片本身）之後按 ← →：會換題**（cur d8→d2，ask.html 收到 ArrowLeft）。
  - ✗ **從羅盤點開後直接按 ← →：沒反應**。網頁事件順序 `[focus][focus][blur]`（加了 MoveFocus 後 `…[focus][blur]`），最後失焦，方向鍵沒進網頁。
    已排除：不是 TakeKeys（2c77c3b 起完全不動焦點，照樣 blur）、不是設 form.ActiveControl（f38aeef 拿掉）、不是測試工具搶前景（改常駐小幫手後照樣）。
    懷疑：羅盤→卡片時改 Bounds、拿掉 Region 讓網頁 blur，而且之後還有別的東西再拿走一次（2723d1b 的 MoveFocus 拿回來又丟）。
    下一步：①在 Layout／keepTop 每次改 Bounds、Region、BringToFront 時寫 log（ORBIT_DEBUG=1 → %LOCALAPPDATA%\Orbit42\agent.log）跟 DevTools 的 blur 時間對；
    ②試展開時先不拿掉 Region（card 模式也設成整張矩形的 Region）、先改大小再顯示；③查 keepTop 的 BringToFront 是不是在展開後觸發。
  - 12-02 14:20 起（Hana 接手，T1202141419）：1d10f2d 網頁端剛點開 2 秒內的 blur 不算解除、焦點回來照收（ask.html 共用，Mac 不會這樣 blur 不受影響）；原生端展開後 150／500ms 再 MoveFocus；
    ORBIT_DEBUG=1 時 agent.log 記 `ASK bounds／region／askKey／controller Got/LostFocus／page focus/blur／page key`（8946396 加失焦當下 Win32 焦點視窗、網頁收到的按鍵）。
    實測（1d10f2d）：點羅盤 → 展開時照舊 LostFocus/blur 再 GotFocus（armed=true），150／500ms 那兩次 MoveFocus 各自也是「blur→focus」；**最後一次 focus 後約 0.5 秒（14:23:07.077）又 LostFocus**，之後 → 沒換題。
    小幫手在那段時間沒送任何東西 ⇒ 是 Orbit42 自己（或別的視窗）拿走。下一輪看 8946396 記的「LostFocus → 焦點視窗類別」。
    注意：14:23:08～20 有不是小幫手送的操作（SPHERE focus 連發、14:23:14 收起、14:23:16 真的點了羅盤）⇒ 可能是 Keng 在用 Surface，已在卡片上問；確認前不重裝。
  - 第 4 批先查（12-02）：Surface 的 Claude Code 2.1.334 **有** `--bg`／`attach`／`agents`／`logs`／`stop`，`claude agents --json` 列得出背景 session（pid、id、cwd、kind、status、state）⇒ 第 4 批做得成。
  - 第 3 批先查（12-02）：Mac `Sources/Orbit42/ModelWindow.swift`：stl/obj/ply/usd 直接讀；STEP/IGES/BREP/FCStd/3MF 走 `freecadcmd` + `cad_to_mesh.py` 轉 o42m；GLB/FBX/blend 走 Blender。
    Surface 上 FreeCAD、Blender 都沒裝（有 Python 3.11、winget）。選項：①照 Mac 用 FreeCAD（要裝、偵測不到就提示）②網頁裡 occt-import-js（WASM，免裝）③Windows 先不支援 STEP ⇒ 開工時在卡片問 Keng。GLB 用 three.js GLTFLoader 不用轉。
  - **14:44 Keng 確認 14:23 那段是他在試**。重裝 8946396 後：點羅盤 → 1 秒後按 → ⇒ **1/2 → 2/2 換題 ✓**（agent.log `page key ArrowRight armed=true`）；再 Esc 收起 → 點羅盤 → ← ⇒ 2/2 → 1/2 ✓、Esc 收起也有效 ✓。
    結論：方向鍵靠 1d10f2d（剛點開 2 秒內的 blur 不算解除＋展開後再 MoveFocus）就好了；14:23:07 那次失焦是 Keng 當時在點。
  - 答完還焦點，用真題目測（`orbit.exe sat new claude --name AskTest` 開測試衛星，用它的 CLAUDE_CODE_SESSION_ID 跑 `orbit.exe card --ask`，選項寫明是測試、回 OK 就好）：
    - 先抓到一個更大的問題：**Windows 答案卡作答根本送不進 Orbit42 自己的衛星**——BoardActions.Answer 走 TermSend（AttachConsole 掛上對方主控台打字），
      衛星是 ConPTY ⇒ `AccessDenied`；退而走 Peer 跨 session 訊息，又被衛星裡的 Claude Code 擋（bypass 模式「Held peer message … not delivered」）；答案卡過一會又跳回來。
      修法（bd7fce3）：Win App 把 `BoardActions.TypeInto` 換成「session 是自己的衛星（SessionFile pid／ProcTree）就寫進它的 ConPTY 輸入：字、停 150ms、\r」，不是才走 TermSend。
      實測：`BOARD answer 2e359ac4 term → Sent 已寫進衛星「AskTest」`，衛星收到「測試回答一…」並回 OK ✓（重測 4 次都送到）。
    - 還焦點原本沒作用：點羅盤那一下 form.ActiveControl 已經是答案卡自己 ⇒ `back` 沒記到。修法（bd7fce3）：keepTop 每 300ms 用 GetGUIThreadInfo＋Control.FromChildHandle 記「答案卡以外最後拿鍵盤的控制項」，
      答完（askFocusBack）且鍵盤還在答案卡裡才還；是 WebView2（衛星終端機）就 Focus()＋它的控制器 MoveFocus。
      實測（5fa3586 版，最終版）：點終端機 → 稍後再答 → 點羅盤 → 按 1 作答 → 按 z ⇒ log `focusBack → WebView2「Orbit42」 in SatWindow inAsk=True`，400ms 後 `active=TEXTAREA.xterm-helper-textarea xtermTA=true hasFocus=true`，
      DevTools 讀衛星 textarea＝「ㄈ」（注音的 z）✓。沒修前（14:50）同樣流程 z 進的是答案卡網頁（`page key z armed=false`）。
    - 曾試在衛星頁加 `window.orbitFocusTerm()`（Web/index.html 共用），證實不需要（MoveFocus 後 xterm 就拿到），已拿掉，Web/index.html 沒動。
    - 順手：`orbit sat new` 不帶 --cwd 時回報寫「C:\Users\An Kang」，實際開在 `~\Orbit42` ⇒ 回報改用 ClaudeTrust.WorkDir（只編譯過，下次安裝一起驗）。
  - Surface 收尾（15:30）：Orbit42 用一般模式重開（不帶偵錯、不開 DevTools 埠），排程 Orbit42Hana 已刪；**AskTest 測試衛星還在**（session 2e359ac4，~\Orbit42，裡面只有 5 次「測試回答一」與 OK），輸入框已清空。
- 測試工具（都已從 Surface 清掉，要用時照這個重建）：
  - 常駐小幫手（排程只開一次、隱藏）：讀 `%TEMP%\orbit-agent-cmd.txt` 一行一個 `click x,y`／`keys 25,27`（十六進位 VK）／`shot 名字`／`quit`，做完寫 ack。**不要每一步都開新排程**：每開一次 pwsh 就搶一次前景，按鍵會送丟或讓網頁 blur。
  - 送鍵時**不可單按放 Alt**（視窗會進選單模式，方向鍵被吃掉）。
  - DevTools：用 `WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--remote-debugging-port=9229` 開 Orbit42（只綁 127.0.0.1），在 Surface 用 ClientWebSocket 連 `http://127.0.0.1:9229/json` 裡 ask.html 那個 target，送 Runtime.evaluate。
  - 點錯地方的坑：卡片上題目上方的名字是「跳到它的終端機」（會開衛星、收起卡片），不要點那裡測焦點。
  - 示範資料：`ORBIT_BOARD_DEMO=1` 開 Orbit42（d2、d8 兩題）；測完用一般模式重開。

### 第 1 批（12-02，Surface-YF，分支 win/catch-up-a405b15）

順手修掉的舊問題：**Windows 版從 11-26 改名（7fdeb0c）起就編不過**——Win App 自己的 `Program` 跟引擎的 `Orbit42.Program` 同名（CS0436），
`Orbit42.Program.RunEmbedded` 找不到。Win App 那個類別改名 `Launcher`，Surface 上 `pack.ps1` 編譯、安裝都過了。

Mac 上：`dotnet test`（DOTNET_ROLL_FORWARD=Major）395 項，394 過；唯一失敗的 `BoardReaderTests.IncrementalCwds` 在 `main` 上本來就失敗（跟這批無關）。新加 `CatchUpTests` 5 項全過。

Surface 上（用這個分支編出來的 orbit.exe，ORBIT_HOME 指暫存資料夾，不碰真的看板）：

| # | 實測 | 結果 |
|---|---|---|
| 1 | 秘書跑 `orbit sat new` 經 guard-push | 不擋 ✓ |
| 2 | 組員跑同一條 | 擋、開放行單 ✓ |
| 3 | 沒有 session_id 跑同一條 | 直接擋（「只有秘書能用」）✓ |
| 4 | 組員被擋的說明 | 寫「卡片 --ask 不要放「放行！單號」選項」✓ |
| 5 | 秘書 `orbit release <單號>` | 放行成功 ✓ |
| 6 | 組員卡上「放行！同一張單」那題 | 當下撤掉（ask／options 清掉、history 記 release-withdraw）✓ |
| 7 | 再按一次同一張單 | 「已在 12:58 由秘書放行過（release 指令），不用再按」✓ |
| 8 | `orbit sat` 用法 | 印用法 ✓ |

Surface 螢幕上（pack.ps1 安裝這個分支的 App，視窗用排程彈到桌面逐步顯示）：

| # | 實測 | 結果 |
|---|---|---|
| 9 | 安裝、打開 | 開起來，上次的「Claude 1」衛星接回 ✓ |
| 10 | 從 ssh 跑安裝版 `orbit.exe sat new claude --cwd …\orbit-catchup --name SatTest` | 回「已在 Orbit42 開一顆 Claude 衛星：SatTest（C:\Users\An Kang\orbit-catchup）」，畫面多一顆叫 SatTest 的衛星、資料夾正確 ✓ |
| 11 | 點球體空白處 | 兩顆衛星收起，blank.log「收起 2 顆」✓ |
| 12 | 再點一次 | 兩顆叫回、位置大小跟收起前一樣，blank.log「叫回 2 顆」✓ |

沒有在 Surface 上實測的：網頁載好重套深淺色（只改一行呼叫）、測試實例存活上限（只對 ORBIT_OFFSCREEN 測試實例）。
留在 Surface 上的：裝好的 Orbit42 是這個分支版；SatTest、Claude 1 兩顆衛星停在 Claude Code 的「信任這個資料夾？」提示（沒替 Keng 按）；原始碼在 `C:\Users\An Kang\orbit-catchup`。臨時排程、腳本、截圖都已清掉。
