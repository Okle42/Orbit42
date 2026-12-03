# cool42 併進 Orbit42：Windows（W 段，T1203190503，Zack 12-03）

總計畫見 `docs/cool42-merge-plan.md`。這份寫 Windows 版：讀數做了什麼、Surface 實測、控制（風扇、降頻守門員）的可行性與風險。

## 讀數（已做，分支 win/cool42）

| 讀什麼 | 從哪讀 | 要管理員？ | Surface Laptop 2（i5-8250U）實測 |
|---|---|---|---|
| CPU 使用率 | 效能計數器 `\Processor Information(_Total)\% Processor Utility`（跟工作管理員同一個數） | 不用 | ✓ 34–95% |
| CPU 實際頻率 | `Processor Frequency` × `% Processor Performance` ÷ 100 | 不用 | ✓ 1.6–2.0 GHz |
| 效能上限 | `% Performance Limit`（低於 100＝被省電或溫度壓住） | 不用 | ✓ 88%（插電、平衡模式） |
| 吃 CPU 的程式 | 兩次 `Process.TotalProcessorTime` 相減 | 不用（系統程序讀不到就略過） | ✓ msedgewebview2、OpenConsole、claude |
| 機器溫度 | 效能計數器 `\Thermal Zone Information(*)\High Precision Temperature`（ACPI 熱區，0.1 K） | 不用 | ✗ 這台沒有熱區執行個體 |
| 機器溫度（舊路） | WMI `root\wmi MSAcpi_ThermalZoneTemperature` | 要，而且很多機器不支援 | ✗ 用管理員查也是「不受支援」，所以沒用這條 |
| CPU／GPU 溫度、風扇轉速 | 使用者自己開著 LibreHardwareMonitor（或 OpenHardwareMonitor）時，讀它發佈的 WMI `root\LibreHardwareMonitor` 的 Sensor | 讀不用；LHM 本身要管理員＋驅動 | 沒測（Surface 沒裝 LHM；Orbit42 不替使用者裝） |
| 風扇 | Windows 沒有標準的風扇轉速 API（`Win32_Fan` 幾乎都是空的） | — | Surface 的 PnP 裝置裡沒有風扇 |

- 格式：跟 Mac cool42 Snapshot 一樣（`time`、`controlTemp`、`cpuMax`、`cpuAvg`、`gpuMax`、`fans[{rpm,min,max}]`、`level`、`sensorOK`、`guardRunning`），
  另外加 Windows 才有的 `platform:"windows"`、`cpuPercent`、`cpuMHz`、`perfLimit`、`topProcesses`、`source`。
  寫在 `%LOCALAPPDATA%\Orbit42\cool\state.json`（之後 P3 的 `orbit cool status` 可以讀這份）。
- 程式：`Engine/windows/Shared/WinCool.cs`（純函式、測試 `WinCoolTests`），取樣 `Engine/windows/Orbit42.Engine.Win/Board/WinCoolSampler.cs`
  （球體要資料時才取，5 秒一次、在背景執行緒，UI 不等）。
- 球體：讀得到溫度才送 `heat`（左側溫度刻度、外環變色、語音「機器現在幾度」，跟 Mac 一樣）；散熱卡 `cool` 加 `notes`，
  讀不到的寫「讀不到」，滑鼠移上去看原因；Windows 不能調風扇 ⇒ 不畫「曲線／系統／全速」鈕；時脈列換成「CPU 使用率 · 頻率」＋右邊效能上限。
  `sphere.html` 是 Mac／Windows 共用：新的畫法只在 `cool.platform === "windows"` 時走，Mac 那條沒動。
- 等級門檻：warm 80、hot 90、critical 98°C（Intel／AMD 筆電 TjMax 多在 100 上下，比 Mac cool42 的 80／95／108 低一截）。
  ACPI 熱區的溫度不一定是 CPU 本身，所以只放 `controlTemp`，不冒充 `cpuMax`。

## 溫度守門員服務（12-03 Keng 選「全部做」，已做）

- `Engine/windows/coolsvc`（Orbit42Cool.exe，跟著安裝包放在 `coolsvc\`）：Windows 服務（LocalSystem，自動啟動）。
  - 讀數：LibreHardwareMonitorLib 0.9.6＋PawnIO 驅動（有簽章；winget `namazso.PawnIO` 2.2.0），讀 CPU／GPU 溫度、風扇，每 5 秒寫 `%ProgramData%\Orbit42\cool\hw.json`。
  - 守門員（`Shared/CoolGuard.cs`，純函式＋測試）：CPU ≥ 90°C 連續 10 秒 ⇒ 電源計畫「處理器最大狀態」壓到 80%；
    壓了 30 秒還是熱 ⇒ 再 −10，最低 60%；≥ 98°C 直接 60%；< 80°C 連續 30 秒 ⇒ +10，回到原本的值為止。插電／電池兩組都套，原本的值是上限。
  - 安全：第一次壓之前把原本的值備份在 `power-backup.json`；服務停止、關機、下次啟動（當機、斷電後）都先改回原本的值。
    `%ProgramData%\Orbit42\cool` 只有 SYSTEM／管理員能寫（一般使用者只能讀），門檻檔 `guard.json` 也放這裡（測試用；不合理的值不用）。
- 安裝：球體散熱卡溫度讀不到時有「裝溫度守門員」鈕 ⇒ UAC（使用者自己按「是」）跑 `coolsvc\Orbit42Cool.exe install`：
  winget 裝 PawnIO → 複製到 `%ProgramFiles%\Orbit42\CoolService`（服務不從使用者可寫的資料夾跑）→ `sc create` 並啟動。
- 移除（管理員）：`Orbit42Cool.exe uninstall`（上限改回、刪服務與檔案）；加 `--pawnio` 連驅動一起移除（PawnIO 是共用驅動，預設留著）。
- App：`WinCoolSampler` 優先讀 hw.json（30 秒內的才算），來源寫「Orbit42 溫度守門員」；散熱卡多一列「溫度守門員 · 處理器上限壓到 N% · 降溫中」。

### Surface Laptop 2 實測（12-03 20:22–20:35）

- 安裝：PawnIO 裝好（服務 RUNNING）、Orbit42Cool RUNNING；Defender 沒有新的偵測紀錄。CPU 溫度讀到 60–74°C，球體「機器溫度 · 正常 67°C」。
- 守門員：這台跑 8 條忙迴圈最高只到 74°C，碰不到 90 ⇒ 暫時用 guard.json 把門檻調到 hot 60／cool 58 實測：
  處理器最大狀態 100 → 80（0x50）→ 70（0x46），降溫後 80 → 90（0x5a）→ 100（0x64）並刪備份；球體顯示「處理器上限壓到 90% · 降溫中」。
- 停服務：上限從 90% 改回 100%（插電／電池都是 0x64），備份檔刪掉；刪 guard.json 重開後門檻回到 90／98／80。
- 移除→重裝：第一次從安裝資料夾裡跑 uninstall 刪不掉自己的檔（已修：交給幾秒後的 cmd 刪）。

## 控制（研究紀錄）

### 1. 讓 Surface 這類機器也讀得到 CPU 溫度

Windows 不開放 CPU 溫度給一般程式；要讀 CPU 內部的溫度暫存器（MSR）一定要核心驅動程式。

| 做法 | 要什麼 | 風險 |
|---|---|---|
| A. 使用者自己裝 LibreHardwareMonitor、開著，Orbit42 讀它（**已做**） | 使用者自己裝、每次用管理員開 | Orbit42 不碰驅動；但要使用者自己記得開 |
| B. Orbit42 內建一個 Windows 服務（LocalSystem）帶 LibreHardwareMonitorLib 讀感測器，寫 state.json | 安裝時要管理員；會載入核心驅動（LHM 新版用 PawnIO，舊版 WinRing0） | WinRing0 已被 Microsoft 列為有漏洞的驅動、Defender 會擋；PawnIO 要另外裝、簽章狀況要再查；企業電腦常被 IT 擋；裝壞了要能完整移除 |
| C. 不讀 CPU 溫度，只用效能上限＋使用率判斷「被壓住」（**現在的樣子**） | 不用 | 沒有溫度數字；有些機器的效能上限會因為省電而低於 100，不一定是熱 |

### 2. 風扇調速

- Windows 沒有通用的風扇控制 API。各家筆電走自己的路：Dell（BIOS／Dell Command）、Lenovo（Vantage、EC）、HP、ASUS（Armoury Crate）；
  桌機主機板要寫 Super I/O 晶片（FanControl、NBFC 這類工具，都要核心驅動＋管理員）。
- 直接寫 EC／Super I/O 寫錯可能讓風扇停轉、機器過熱，或讓 BIOS 設定亂掉；每一款機器都要個別實測。
- Surface Laptop 2（i5）這台**沒有風扇裝置**，在這台上沒得測。
- 建議：Windows 版先不做風扇調速；真的要做，只做「某一款有人在用的機器」並在那台實測。

### 3. 降頻守門員（cool42 hook 的 wait／block）

| 做法 | 要什麼 | 風險 |
|---|---|---|
| A. 只讀：效能上限低、溫度 hot 時，Claude Code hook 先等一下再跑重的指令（P3 `orbit cool check` 的 Windows 版） | 不用管理員 | 沒溫度的機器只能看效能上限，判斷會比較粗 |
| B. 熱了就調低「處理器最大狀態」（`powercfg /setacvalueindex SCHEME_CURRENT SUB_PROCESSOR PROCTHROTTLEMAX 80`，降溫後改回） | **要改電源計畫**；目前使用者的計畫多半不用管理員，但沒實測 | 改到使用者的電源設定；程式當掉沒改回來會一直慢；筆電插電／電池兩組值要分開 |
| C. 切 Windows 的「電源模式」（最佳效率／平衡／最佳效能） | 沒公開的 API（`PowerSetActiveOverlayScheme`） | 沒公開＝哪天改版可能失效；也是改使用者的設定 |

建議順序：先做 3A（不改任何設定）；1B、2、3B、3C 都要改系統或裝驅動，Keng 點頭才做。
