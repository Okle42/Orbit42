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

## 實測紀錄

（每批做完補）
