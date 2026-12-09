# Orbit42 for Windows（開發中）

對象：傳統主控台視窗（conhost）與 Windows Terminal ＋ Claude Code。功能目標與 macOS 版相同。

| 階段 | 內容 | 狀態 |
|---|---|---|
| W0 | 光暈跟隨主控台視窗（移動、縮放、疊放、最小化）；AI 程序 → 主控台視窗對應 | ✅ e2e 21/21 |
| W1 | Claude Code hooks → 紫／綠／紅；Windows Terminal；按鍵／點擊清除；系統匣圖示；開機啟動 | ✅（見 W1-結果.md） |
| W2 | 設定視窗（三種狀態同一頁）；六種光芒；動態島（系統匣）；全螢幕邊緣光 | ✅（見 W2W3-結果.md） |
| W3 | 自動排版（每台螢幕各自排，Ctrl+Alt+L） | ✅（Windows 預設關） |
| W4 | 打包單一 exe（Orbit42.exe 內含 runtime／Orbit42-small.exe），雙擊安裝、「設定 > 應用程式」解除安裝 | ✅（見 W2W3-結果.md 的 W4 一節） |
| W5 | hook 端：卡片、閘門、放行（`orbit brief／card／title／guard-push／preview-check／names／captain／release`，Mac 版移植，資料檔格式相同） | 🟡 macOS 上單元測試＋跟 Mac 版 preview-check 逐條比對一致；**Windows 真機都還沒跑過**（見下） |
| W6 | Orbit42 3D 辦公大樓（WebView2＋three.js r170，「卡片／大樓」切換）：大樓剖面、桌子＝AI 數、方塊角色狀態色、樓層主題、點角色看卡片 | 🟡 Mac 上 build／單元測試／瀏覽器示範截圖過；**還沒在 Windows 真機驗證**（WebView2 載入、點角色回傳、單一 exe 解出網頁、Surface 內顯效能都沒實測） |

### W5：hook 端（卡片、閘門、放行）

邏輯在 `orbit\Core\`（不碰 WinForms、不呼叫 Win32），子指令在 `orbit\HookCli.cs`；測試 `tests\Orbit42.Engine.Tests\HookTests.cs` 在 macOS 上跑。
安裝器（`Orbit42.Engine.Win\InstallerHooks.cs`）多裝三組 hook：SessionStart → `brief`、UserPromptSubmit → `title`、PreToolUse(Bash) → `guard-push`（都不 async）；
舊版裝過的升級時只換掉 Orbit42 自己的 hook 組，卸載照樣回到安裝前的位元組。
資料都在 `%LOCALAPPDATA%\Orbit42\board\`：`cards\`、`names\`、`captain-inbox\`、`captain.json`、`permits\releases.jsonl`、`permits\preapprovals.json`、`guard\preview.tsv`、`guard\pushes.jsonl`，
欄位與時間格式跟 Mac 一樣。測試用的路徑變數同 Mac：`ORBIT_CAPTAIN_INBOX`、`ORBIT_RELEASE_LOG`、`ORBIT_PREAPPROVAL_LOG`、`ORBIT_PREVIEW_RULES`、`ORBIT_LOCAL_CONFIG`、`ORBIT_CLAUDE_DIR`，外加 `ORBIT_HOME`。

**沒在 Windows 真機驗證過的**（都只在 macOS 上用 `dotnet` 跑過）：
- 整條 hook 流程（Git Bash 跑 orbit.exe、stdin 的 hook JSON、stdout 的中文、`CLAUDE_CODE_SESSION_ID` 在 Bash 工具裡有沒有）。
- 寄給秘書（`Peer`）：Windows 版 Claude Code 的 `messagingSocketPath` 長什麼樣子沒看過；`\\.\pipe\…` 當 named pipe、其他當 AF_UNIX socket。連不上就單子留在收件匣（delivered=false），新秘書跑 `orbit captain` 會看到。
- NativeAOT 版 orbit.exe（Mac 上只做到 build 時 AOT 分析器 0 警告、trimmed publish 0 警告）。
- git／gh 從 PATH 找 `git.exe`／`gh.exe`；`cd /c/Users/…` 這種 Git Bash 路徑換成 `C:/Users/…`。

**跟 Mac 不同、刻意的**：`title` 不帶 `terminalSequence`、做完時也不補寫視窗標題（W1 的 WT 分頁判斷靠主控台標題）；只輸出 `sessionTitle`＋`additionalContext`。
`brief` 沒有自動接手、`card --kind wrapup` 只存卡片（沒有自動 /clear）。`orbit.exe` 也算 orbit 自己的指令（不預告）。
規則清單照 Mac：Windows 的暫存區（`%TEMP%`、`C:\Users\…\AppData\Local\Temp`）**不算**暫存區，rm 到那裡會被擋；要放寬改 `preview.tsv`。

**還沒做**：事先放行的「回答」UI（Windows 看板還不寫 `preapprovals.json`，只會讀與用掉）、預告合併送秘書（`notice` 只進收件匣）、roster／task／b1、自動交接。

## 做法（對照 macOS 版）

- **找視窗**：`AttachConsole(AI 的 pid)` → `GetConsoleWindow()`，不用猜標題（在 `orbit.exe console` 子行程裡做）。
  conhost 拿到的就是視窗本身；Windows Terminal 拿到 ConPTY 的 `PseudoConsoleWindow`，它的 **owner** 是目前裝著該分頁的 WT 視窗。
- **光暈**：點擊穿透、不搶焦點的 layered window；位置用 DWM 的 `EXTENDED_FRAME_BOUNDS`（`GetWindowRect` 含隱形邊框會偏幾 px）。
  預設**朝內**（設定頁「光暈方向」，`settings.json` 的 `general.direction`）：光暈剛好蓋住視窗可見範圍、放在目標**正上方**
  （插在原本目標上面那個視窗底下；目標是一般視窗最上層時用 `HWND_TOP`，永遠不設 topmost），從邊緣往內漸淡、中間完全透明；
  點目標時目標會先跳到光暈上面，前景／疊放事件在幾十 ms 內把光暈放回去。**朝外**＝原本的做法，`SetWindowPos(glow, target)` 放在目標正下方。
- **跟隨**：out-of-context WinEvent hooks（移動、前景切換、疊放、最小化、關閉），外加 250ms 看門狗；只在有光暈時才開。
- **省資源**：光環點陣圖只在視窗大小或狀態改變時重畫；呼吸只改圖層透明度，不重畫。
- **hook → agent**：`orbit.exe emit` 經 named pipe `\.\pipe\Orbit42-<SID>` 送一行 JSON；200 ms 內一定結束、永遠 exit 0。
- **清除**：有綠的時候才裝 low-level 鍵盤／滑鼠 hook；WT 多分頁時用唯讀的標題比對判斷哪個分頁在畫面上。

## 已知坑

1. 主控台視窗底下掛著看不見的輔助視窗（輸入法等），判斷「光暈在正下方」要跳過看不見的視窗。
2. 高 DPI：`DwmGetWindowAttribute` 永遠回傳實際像素，`GetWindowRect` 會依呼叫者的 DPI 感知被縮放；量測程式也要宣告 Per-Monitor V2。
3. Windows 11 預設把 PowerShell 開在 Windows Terminal；測試用 `conhost.exe powershell` 明確開傳統視窗。
4. SSH 工作階段看不到使用者桌面，要顯示視窗的測試必須用互動式排程工作跑。
5. WT 的每個分頁假視窗都回報 visible，看不出哪個分頁在前面（見 W1-結果.md 的標題比對）。
6. `wt.exe` 參數裡的 `;` 是子指令分隔，引號裡面也一樣；測試分頁用 `-File 腳本` 帶參數。
7. 殺掉 WT 分頁裡的 shell 不會關分頁（非 0 結束碼會留著）；測試分頁要自己正常結束。
8. Claude Code 在 Windows 用 Git Bash 跑 hook：路徑要加引號、用正斜線；Git Bash 還會把 `/exit` 這種參數轉成 `C:/Program Files/Git/exit`（`MSYS_NO_PATHCONV=1`）。
9. 權限提示與 AskUserQuestion 的 Notification 都晚約 6 秒到，紅色改接 PermissionRequest／PreToolUse。
10. Windows PowerShell 5.1 呼叫原生程式會吃掉參數裡的雙引號；含中文的 .ps1 要存成 UTF-8 with BOM。

## 建置、安裝與測試

```powershell
cd windows\Orbit42.Engine.Win
dotnet build -c Release                                  # 同時 build orbit.exe，放在 Orbit42Agent.exe 旁邊
bin\Release\net8.0-windows\Orbit42Agent.exe --install    # 複製到 %LOCALAPPDATA%\Orbit42\bin、合併 hooks、開機啟動、啟動 agent
bin\Release\net8.0-windows\Orbit42Agent.exe --status
bin\Release\net8.0-windows\Orbit42Agent.exe --board-dump | Out-String   # Orbit42看板卡片 JSON（唯讀；WinExe 要接管線 PowerShell 才會等它）
bin\Release\net8.0-windows\Orbit42Agent.exe --board-window               # 只開 Orbit42 球體視窗（不送出、不出聲，不開 pipe、不發光）；agent 裡從系統匣「Orbit42…」開
bin\Release\net8.0-windows\Orbit42Agent.exe --board-window --board-demo --size 820x700 --shot a.png --exit-after-shot   # 示範卡片的球體截圖驗收
bin\Release\net8.0-windows\Orbit42Agent.exe --uninstall  # 停 agent、移除 hooks（settings.json 回到原本位元組）、移除開機啟動

# W0：光暈跟隨（會開兩個測試視窗並自動移動它們；-Direction inward（預設）或 outward）
powershell -File ..\tests\w0_e2e.ps1 -Agent bin\Release\net8.0-windows\Orbit42Agent.exe -Out w0_result.txt -Direction inward
# W2：六種款式（對齊、疊放、點擊穿透、切換前景、CPU、截圖）
powershell -File ..\tests\w2\w2_glow.ps1 -Agent bin\Release\net8.0-windows\Orbit42Agent.exe -Work $env:TEMP\sw42-glow -Direction inward
# W1：真實 Claude Code（需先 --install；會開一個 conhost 和一個 WT 視窗各跑一個 Haiku）
dotnet build -c Release ..\tests\Sw42Probe
powershell -ExecutionPolicy Bypass -File ..\tests\w1_e2e.ps1
```

Orbit42 視窗（`Orbit42.Engine.Win\Board\View\BoardForm.cs`）：只有智能體球體（WebView2＋`Board\Web\sphere.html`，SphereHost）。
T1210010827 照 Mac af97483／bd80517 拆掉了卡片畫面（部門島）和 3D 辦公大樓，還要用的動作搬家：
- 放行、派工給它⋯、退回並補指示⋯、丟回待辦⋯、重新審核、拷貝 Session ID ⇒ 衛星／戰情列右鍵（`cardMenu`，項目在 `Board\CardMenu.cs`）
- 新任務 ⇒ 球體「＋新衛星」（`newTask`）；交給秘書 ⇒ 球體的輸入框
- 保全（Wi-Fi 狀態、立即掃描、定時巡邏、push 守門紀錄與「放行一次」）⇒ 設定窗「保全」分頁（`Board\Core\Guard.cs` 的 GuardService）
- AI 審核、自動收尾、ctx 門檻 ⇒ 設定窗「一般」
- 天氣、城市、知識圖譜、重新裝潢、B1 留言板、閒晃：跟 Mac 一樣拿掉
每 1.5 秒重讀看板；只有正式 agent 會自動審核、派工回報、ctx 收尾、保全巡邏。視窗看不到時把 WebView2 藏起來。
WebView2 Runtime 不在（`ORBIT_NO_WEBVIEW=1` 可模擬）或球體頁面壞掉 ⇒ 視窗中間一段說明，不跳例外。
網頁檔：`dotnet build` 複製到 exe 旁的 `Web\`；單一 exe 從內嵌資源解到 `%LOCALAPPDATA%\Orbit42\office-web\<版本>\`（資料夾名沿用舊的）。
測試用：`ORBIT_BOARD_DEMO=1`（示範卡片）、`ORBIT_BOARD_THEME=light|dark`、`ORBIT_OPEN_BOARD=1`（agent 啟動就開 Orbit42）、`ORBIT_EXIT_AFTER=N`。

偵錯：環境變數 `ORBIT_DEBUG=1` ⇒ `%LOCALAPPDATA%\Orbit42\agent.log`；`ORBIT_STATUS_FILE` ⇒ agent 狀態 JSON；
`ORBIT_PIPE`／`ORBIT_HOME` ⇒ 測試用的獨立 pipe 名稱與資料夾；`ORBIT_CLAUDE_DIR` ⇒ 看板讀哪一份 `.claude`（預設 `%USERPROFILE%\.claude`）。設了 `ORBIT_PIPE` 的測試 agent 不會排版，
除非同時給 `ORBIT_ONLY_WIDS`（白名單；加 `ORBIT_ARRANGE_ONLY_LISTED=1` 則只排名單裡的視窗）。

## 跟 Mac 版的差異：名字標示（11-25）

Mac 版每張卡固定兩行「職責 · 主專案／工作標題」（`Engine/Sources/Orbit42Core/WorkLabel.swift`），由派工單或開工卡定住。
Windows 版的核心還沒移植：`board\jobs`、`--role`／`--title` 都不認得，球體清單照舊顯示 session 名與自報的任務。
球體網頁是同一份，Windows 沒送 `faded`，列的順序由 C# 決定，畫面不受影響。
名卡拖動排序（`CardOrder.swift`）也是 Mac 版才有：Windows 沒送 `orderable`，網頁就不開拖動、選單與鍵盤排序，畫面照舊。
