# Orbit42

**一顆球，接上各家 AI 的大腦。** 用你已經有的 AI 帳號登入——Claude、ChatGPT、Antigravity——每個 AI 工作者都是一顆繞著球轉的衛星。點衛星，它真的終端機就在旁邊打開，不用再在一堆終端機視窗裡找。

**42 系列**作品之一，作者 [Okle42](https://github.com/Okle42) · [English](README.md)

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-sphere-dark.png"><img src="docs/images/orbit42-sphere-light.png" alt="Orbit42：AI 工作者像衛星繞著球體轉，右上角打開「新衛星」選單（Claude／Antigravity／ChatGPT）" width="900"></picture>
</p>

## 下載與安裝

1. 到[最新版 Release](https://github.com/Okle42/Orbit42/releases/latest) 下載 **Orbit42-&lt;版本&gt;.dmg**。
2. 打開 DMG，把 **Orbit42** 拖到「**應用程式**」。
3. 從「應用程式」打開 Orbit42。App 有 Developer ID 簽章、經過 Apple 公證，macOS 會直接打開、不會跳警告。
4. 在登入畫面至少登入一家 AI。每一家跑的是它官方的 CLI，要先裝好：

| 衛星 | 跑的 CLI | 安裝 |
|---|---|---|
| Claude | Claude Code（`claude`） | [claude.com/claude-code](https://claude.com/claude-code) |
| ChatGPT | OpenAI Codex CLI（`codex`） | [github.com/openai/codex](https://github.com/openai/codex) |
| Antigravity | Google Antigravity CLI（`agy`） | [antigravity.google](https://antigravity.google) |

5. 選用：**用 Google 登入** Orbit42 帳號，方案跟著帳號走、換台 Mac 也一樣。
6. 按「**＋ 新衛星**」，選一家。

需要 macOS 14（Sonoma）以上，Apple 晶片和 Intel 都可以。衛星裡的網頁面板要有 Google Chrome。

> [!IMPORTANT]
> **原始碼公開，不是開源。** 可以閱讀、個人試用；不可商用或散布。見 [LICENSE](LICENSE)。

## 一眼看懂

| | |
|---|---|
| 🛰️ **衛星** | 每個 AI 工作者是一顆衛星。工作中的會發亮、轉得比較快；閒著的慢慢飄。 |
| 🖥️ **真的終端機** | 點衛星，終端機從右邊滑出來，看到的跟一般終端機裡一模一樣。 |
| 🔑 **用你自己的帳號** | 跑的是各家官方的 CLI，登入、額度、更新都是各家自己的；Orbit42 不經手你的金鑰。 |
| 🧠 **三種大腦** | Claude、ChatGPT、Antigravity 衛星都會在球體上顯示狀態，重開後接回同一段對話。 |
| 🌙 **背景 session** | 已經在背景跑的 Claude Code session 可以拉進來看；關掉只關檢視，它照常跑。 |
| 📱 **iPhone** | 配對 iPhone App，在手機上看同一批衛星、也能打字。 |

## 點衛星，就是它的終端機

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-terminal-dark.png"><img src="docs/images/orbit42-terminal-light.png" alt="點開一顆衛星：球體讓到左邊，右邊是它的終端機，畫面是 Claude Code 修好版面並跑完測試" width="900"></picture>
</p>

球體讓到左邊，右邊打開這顆衛星的終端機。按 **收起** 只是收起畫面，衛星繼續跑；按 **結束** 才會停掉（拉進來看的背景 session 只會斷開檢視，不會被關掉）。

## 3D 模型直接在 Orbit42 裡看

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-3d-dark.png"><img src="docs/images/orbit42-3d-light.png" alt="一顆衛星上方開著 3D 面板：示範用的帶環行星模型，有等角、前、右、上、線框按鈕，下方顯示尺寸與面數；下面是做出這個模型、用 orbit3d 打開它的 Claude Code 終端機" width="900"></picture>
</p>

按 <kbd>⌘O</kbd>（或把檔案拖進來）就能用 3D 小視窗打開 STL、OBJ、PLY、USDZ 等格式，標題列跟終端機一樣。也能直接開在衛星裡，AI 做出來的 3D 檔就在它的終端機旁邊看。

## 衛星裡開真的 Chrome

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-web-dark.png"><img src="docs/images/orbit42-web-light.png" alt="一顆衛星上方開著 Chrome 網頁（本機的示範價目表），下面是修好網頁、打開預覽的 Claude Code 終端機" width="900"></picture>
</p>

衛星可以在終端機上方打開網頁——背景跑的是真的 Chrome（無頭模式），AI 做出來的預覽就在它工作的地方看。用自己的 Chrome 設定檔，跟你平常的瀏覽器分開，也不開任何網路埠。

## 怎麼運作

```mermaid
flowchart LR
  you([你]) --> sphere["Orbit42 球體<br/>（macOS App）"]
  sphere --> s1["衛星<br/>claude"]
  sphere --> s2["衛星<br/>codex"]
  sphere --> s3["衛星<br/>agy"]
  sphere -. 拉進來看 .-> bg["背景<br/>Claude session"]
  s1 --> p1[(Anthropic 帳號)]
  s2 --> p2[(OpenAI 帳號)]
  s3 --> p3[(Google 帳號)]
  bg --> p1
```

- **用你自己的大腦、自己的帳號。** Orbit42 不自帶 AI。每顆衛星跑的是各家官方的 AI 工作程式——Claude Code（`claude`）、OpenAI Codex CLI（`codex`）、Google Antigravity CLI（`agy`）——登入、工具、額度、更新都是各家自己的。
- **衛星就是真的終端機。** 每顆衛星是一個虛擬終端機，用 [xterm.js](https://xtermjs.org) 畫出來。
- **背景 session 也拉得進來。** 已經在背景跑的 Claude Code session 可以拉進來當衛星（`claude attach`）。
- **引擎。** session 狀態、額度、自檢的引擎和球體在 [`Engine/`](Engine/)。

## 匿名使用統計

Orbit42 **每天最多回報一次**一份很小的匿名統計，讓我們知道有多少人在用。內容只有這些：

| 項目 | 例子 |
|---|---|
| 隨機安裝編號（第一次打開時產生，跟任何帳號無關） | `3f2c…-…` |
| Orbit42 版本 | `0.2` |
| macOS 版本 | `15.4` |
| Apple 晶片或 Intel | `arm64` |
| 那天開了幾顆 Claude／ChatGPT／Antigravity 衛星 | `3／1／0` |
| 那天各功能用了幾次（只有功能名稱和次數） | `card.answer.mac 5`、`err.attach 1` |

**當機與錯誤回報**（另一個開關）：Orbit42 當掉時，下次打開會送出當機的種類和出事的程式位置（函式名），裡面的使用者名字、家目錄、email 會先換掉。選單裡的 **回報問題…** 可以自己寫一句送給我們，送出前會先給你看完整內容。

**不送**你的帳號、email、檔案路徑、衛星名字或你打的任何內容，伺服器也不存 IP。第一次打開 Orbit42 會先告訴你；隨時可以在 **Orbit42 選單 → 傳送匿名使用統計**、**傳送當機與錯誤回報** 分別取消勾選。收件端的程式碼在 [`telemetry/`](telemetry/)。自己從原始碼編的版本完全不送。

## 路線圖

| 階段 | 內容 | |
|---|---|---|
| S1 | 球體＋「新衛星」＋每顆衛星一個真終端機 | ✓ |
| S2 | 大腦接口：Claude、ChatGPT（Codex）、Antigravity 的狀態與續接 | ✓ |
| S3 | 第一次打開時用各家官方登入；用 Google 登入 Orbit42 帳號 | ✓ |
| S4 | 各家額度、內建降頻閘門與風扇守護（來自 [cool42](https://github.com/Okle42/cool42)） | ◀ 下一步 |
| S5 | 完全獨立：只開 Orbit42 就能工作 | |

## 從原始碼建置

需要 macOS 14 以上、Swift 6，以及至少一家的 AI 工具（例如 Claude Code）。

```bash
swift build
.build/debug/Orbit42
```

常用腳本（`scripts/`）：

| 腳本 | 做什麼 |
|---|---|
| `scripts/build_app.sh` | 正式版編譯 → `~/Applications/Orbit42.app`（桌面放捷徑） |
| `scripts/restart_app.sh "原因"` | 結束並重新打開已安裝的 App（紀錄：`~/Library/Logs/Orbit42/restart.log`） |
| `scripts/release_dmg.sh` | 下載版：簽章、公證過的 `dist/Orbit42-<版本>.dmg`（要有 Developer ID 憑證） |
| `scripts/phone_pair.sh` | 顯示 iPhone App 配對用的 QR code／網址（`ios/`，見 `ios/README.md`） |

引擎和球體的原始碼都在 `Engine/`，不需要另外的 repo。

## 致謝

[xterm.js](https://github.com/xtermjs/xterm.js)（MIT）與 [three.js](https://github.com/mrdoob/three.js)（MIT）放在 `Web/vendor/`，附原授權。截圖用的是示範資料。

## 授權

原始碼公開，**不是開源**——© 2026 Okle42。可以閱讀程式碼、在自己電腦上個人非商業試用；未經書面同意不得商用、修改後散布或轉散布。見 [LICENSE](LICENSE)。
