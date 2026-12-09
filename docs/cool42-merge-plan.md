# cool42 併進 Orbit42 計畫（12-03，Keng 定案）

Keng 12-03：「把 cool42 內化」「所有版本都要上，連 Windows 也要」「直接做②整個 cool42 併進 Orbit42、三種電腦都要，cool42 公開版之後不單獨維護」。

起因：阿陞的 2017 Intel MacBook Pro 上，球體左側沒有溫度、風扇。溫度風扇一直是讀另一個產品 cool42 的
`/var/run/cool42/state.json`；沒裝 cool42 就整行藏起來，而 cool42 只做 Apple 晶片。

## cool42 現在有什麼（~/github-repos/cool42，約 6,600 行）

| 區塊 | 檔案 | 要 root？ | 併進 Orbit42 後 |
|---|---|---|---|
| SMC 讀寫（C） | `Sources/CSMC/csmc.c`、`cproc.c` | 讀不用、寫要 | 原樣搬進 `Engine/Sources/CSMC` |
| 感測器取樣、設定、策略 | `Cool42Core/SMC.swift`、`Snapshot.swift`、`Config.swift`、`Policy.swift`、`Profiles.swift`、`Quiet.swift`、`ProcTop.swift`、`GPUStats.swift`、`FreqReader.swift` | 取樣不用；powermetrics 頻率要 | 搬進 `Engine/Sources/Cool42Core`，補 Intel |
| 守門員常駐程式 | `cool42/Guard.swift`（LaunchDaemon，寫 state.json、控風扇） | 要 | Orbit42 內建的特權 helper（SMAppService.daemon） |
| CLI／hook／MCP | `cool42/main.swift`、`Hook.swift`、`Doctor.swift`、`mcp/` | 不用 | `orbit cool …` 子指令；保留 `cool42` 指令名當別名（Keng 的 hook 照常） |
| 選單列面板 | `cool42-panel/*`（約 3,500 行） | 不用 | 不搬：球體左側外環卡已經有同樣資訊 |

## 實測：Intel 讀得到（12-03 阿陞 i5-7267U、macOS 13.7.8，用 cool42 的 csmc.c 直接編）

- 873 個 SMC key；風扇 `FNum`=2，`F0Ac` 1431 rpm（`F0Mn` 1250／`F0Mx` 6336）、`F1Ac` 1530（最高 6864）
- 溫度型別是 `sp78`（Apple 晶片是 `flt `），cool42 的 `SMC.Value.double` 已經會解
- CPU：`TC0P`（55）、`TCXC`（74）、`TC1C`／`TC2C`（每核心 74–75）、`TC0E`／`TC0F`；iGPU：`TCGC`（67）
- ⇒ Intel 只要換感測器前綴（CPU `TC`，GPU `TCG`／`TG`），取樣程式不用改

## 分階段

| 階段 | 內容 | 誰 | 判準 |
|---|---|---|---|
| P1 | 程式搬進 Orbit42（CSMC＋Cool42Core）；沒有 cool42 狀態檔時 Orbit42 自己取樣（不用 root），球體顯示溫度、風扇；Intel 前綴 | Quinn | 阿陞那台（沒裝 cool42）球體看得到溫度、風扇；Keng 那台照舊讀 cool42 守門員的檔 |
| P2 | 守門員改成 Orbit42 內建特權 helper（SMAppService，macOS 13+），風扇曲線、降頻偵測、state.json；接手 Keng 現在的 cool42 LaunchDaemon（設定沿用 /etc/cool42/config.json） | 接手組員 | 新裝只裝 Orbit42 就有風扇控制；Keng 那台換手不中斷 |
| P3 | `orbit cool check/wait/top/status/set-fan`＋MCP 伺服器＋Claude Code hook；`cool42` 指令留成別名 | 接手組員 | 現有 hook、MCP 設定不用改就能用 |
| P4 | cool42 公開 repo 收尾：README 指向 Orbit42、封存（Keng 定案：不單獨維護）；**公開前掃客戶關鍵字、作者寫 Kang** | 秘書／Keng 核可 | repo 封存、沒有新功能 |
| W | Windows：溫度／風扇讀取（LibreHardwareMonitor 或 WMI，需要時用管理員服務）、球體同一份資料格式；控制能做的才做 | Zack | Windows 球體有溫度、風扇 |

## 進度（12-06）

- P1 已裝（75feee9）；P2 已裝（147ad3d＋efc3989），Keng 那台 12-03 20:43 換手、舊 cool42 已解除安裝（`/usr/local/bin/cool42` 改成指向 App 裡 orbit-cool 的捷徑）；阿陞 Intel 筆電 12-04 寫風扇實測通過、12-06 守門員已開
- P3（Quinn）：`orbit-cool mcp` 內建 MCP（Swift、stdio，工具名同舊版 7 個，不再需要 Python／uv／cool42 repo）；`orbit cool <子指令>` 轉給 App 裡的 orbit-cool。
  換 MCP 設定：`claude mcp remove --scope user cool42`，再 `claude mcp add --scope user cool42 -- ~/Applications/Orbit42.app/Contents/MacOS/orbit-cool mcp`
  hook 照用 `/usr/local/bin/cool42 hook`（Keng 那台）；新機器可直接寫 App 裡 orbit-cool 的完整路徑 `… hook`
- P3 Windows（T1210011003）：`orbit cool status|check|wait|top|doctor|mcp`（orbit\Core\CoolCli.cs），唯讀、不用管理員：讀 state.json（30 秒內）⇒ 守門員服務的 hw.json ⇒ 照實寫讀不到。MCP 工具名同 Mac 7 個，`cool42_set_fan` 回「Windows 不能調風扇」。
  MCP 跟 Mac 一樣不由安裝器自動註冊：`claude mcp add --scope user cool42 -- "%LOCALAPPDATA%\Orbit42\bin\orbit.exe" cool mcp`（安裝器的 InstallDir）
- 不可刪：/etc/cool42/config.json、/var/run/cool42、/var/db/cool42、/var/log/cool42.log（新守門員在用）；cool42 repo 的 uninstall.sh 不可再跑

## 注意

- 寫 SMC（控風扇）一定要 root；P1 只讀，不裝任何特權程式
- Keng 那台現在跑著 cool42 守門員（root LaunchDaemon）：P1 讀得到它的檔就用它的，不跟它搶
- cool42 的 Apple 晶片風扇解鎖（Ftst、F0Md）在 Intel 上不同（Intel 用 `FS! ` 位元遮罩），P2 要分開寫、實機測
