# Mac 衛星 3D／看圖／網頁面板規格（給 Windows 第 3 批照做，T1202141419）

12-02 從 Mac 原始碼整理（行號以 win/catch-up-a405b15 分支當時為準）。Keng 12-02 決定：STEP 等 CAD 檔照 Mac 用 FreeCAD 轉，**用到才提示安裝**。

## 1. `orbit 3d`

- 入口：`scripts/orbit3d`、`orbit 3d`（Engine/Sources/orbit/View3DCLI.swift:9-33）。AI 用法：開 `3d <檔>`、新版 `--replace`、看完 `--close`（Card.swift:185）。
- 參數由左到右，模式沿用到下一個旗標：預設 open；`--replace` 之後都 replace；`--close` 之後都當要關的（`all` 照送，其他轉絕對路徑、不檢查存在）。
  `http(s)://` → kind=web；檔案讀不到印「讀不到：X」回 1；`.html/.htm` → web，其他 file。
  一個都沒送：「用法：orbit 3d [--replace] <檔案或網址>... ｜ orbit 3d --close <檔案|all>」回 1。
  成功：「已送出開啟（N 個[，同一系列的舊版先關掉]）；畫面有沒有出來這裡看不到」／「已送出關閉（N 個）」。
- 傳送欄位：object＝路徑／網址／all；`{job, sat, kind: file|web|close, mode: open|replace|""}`。
- 選衛星：CLI 端 job＝`CLAUDE_JOB_DIR` 最後一段；**有 job 就不看 ORBIT_SAT**。App 端 pickSat：sat 認得 → 它；job 對得到 → 它；兩個都空 → topSat（不是 3d- 開頭、沒藏、最上面那顆）；否則 nil。
  開檔／網頁的 targetSat：pickSat → 有 job 就把背景 session 接成衛星 → topSat。一顆衛星都沒有：3D 開獨立視窗；網頁不開、提示「沒有開著的衛星可以放網頁」。
- 系列（ViewFiles.swift:7-16、30-33）：主幹小寫；`(^|[-_. ])v\d+[a-z]?(?=[-_. ]|$)` → `$1v*`（有變且不是整個 `v*` 才用）；否則結尾 `[-_. ]\d+$`（不是從頭比中）換 `_#`。key＝資料夾絕對路徑＋"/"＋主幹，**不比副檔名**。
  測試：box_v3n_plate800≈box_v3o_plate800；plate800≠plate1590；不同資料夾不同；box_v3≈box_v12b；part_2≈part_3；shot1_final≠shot2_final；dev3≠dev4；v3≠v4。
- replace：先關同系列的舊檔再開。close all：發起那顆（沒有就 topSat）面板全關；close 單檔：每顆面板有這檔的都關。面板關到 0 個 → 面板收掉。

## 2. 面板版面

- 在衛星視窗裡：寬 ≥ 900 點左終端機右面板；< 900 上面板下終端機。面板佔 55%，分隔線 6 點可拖（0.25–0.75），線 1 點 白 alpha 0.35。比例不存檔。
- 每顆衛星 3d、web 兩種面板各一塊，同時只顯示一塊；「－」收起（小衛星還在、點它叫回）；✕ 關目前這張。
- 工具列：左 bar、右 nav（「－」、✕、‹、檔案選單、›），高 24、邊距 12、間距 6；選單寬 200（左邊放不下才縮，最小 120）。底下資訊行 11 點等寬。
- history：開過的照順序加、不重複；‹ › 與 ← → 頭尾循環；只有一張時 ‹ › 灰掉但保留。點 ‹ ›／選單後焦點交給面板（a405b15：不然 ← → 進終端機）。
  選單項＝`檔名　時間`（今天 HH:mm、其他 MM-dd HH:mm），長名截中間、hover 全名。
- ✕ 只關這張；最後一張 → 面板＋小衛星收掉。remove 後顯示 `history[min(at − 前面刪掉的數, count−1)]`。
- 重開 App 開回面板（3d、3dCur、3dShown；2.5 秒後；不存在的略過；先展開再載入）。

## 3. 3D

| 類 | 副檔名 |
|---|---|
| 直接讀 | stl obj ply usd usda usdc usdz abc dae scn |
| FreeCAD | step stp iges igs brep brp fcstd 3mf off |
| Blender（→usdc） | glb gltf fbx blend（Windows：glb/gltf 用 three.js 直接讀） |
| 圖片 | png jpg jpeg heic webp gif tif tiff bmp svg pdf |

- 封閉格式：「這是 X 的封閉格式，這裡讀不了。請在原軟體另存成 STEP 再打開」：f3d/f3z Fusion、sldprt/sldasm SolidWorks、ipt/iam Inventor、catpart CATIA、prt NX／Creo、3dm Rhino、skp SketchUp、dwg AutoCAD、max 3ds Max。
- 錯誤：「讀不到這個檔案」「不支援 .X」「檔案是空的或格式不對」「檔案裡沒有可以顯示的 3D 形狀」。
- 載入：材質雙面；包圍盒中心移到原點；zUp 繞 X −90°。zUp：CAD 一律（單位 mm）、stl/ply 一律、其他看檔案 upAxis。丟掉檔案的鏡頭和燈。
- 鏡頭：**正交**；開檔用等角。等角 (0.62,0.45,0.64) up(0,1,0)；前 (0,0,1)；右 (1,0,0)；上 (0,1,0) up(0,0,−1)。位置＝方向×r×10，r＝包圍盒對角線/2；orthoScale＝r×1.05/min(1,寬高比)；near 0.01r far 100r。
- 滑鼠：左拖旋轉；中鍵拖平移（世界距離/點＝orthoScale×2/畫面高）；滾輪 d＝Δy×0.05（觸控板 0.004），scale×＝exp(−d)，限 1e-5～1e7；右鍵選單；點一下（<3 點）選零件（自發光：深 sRGB(0.10,0.35,0.16)、淺 (0.42,0.07,0.05)，資訊改「零件名   X × Y × Z mm」）。
- 右鍵選單：檔名標題（深綠淺紅）｜等角 前 右 上｜線框 透視 爆炸圖（打勾）｜在 Finder 顯示、拷貝檔案路徑、開啟其他檔案⋯。
- 工具列 tag：0 等角 1 前 2 右 3 上 4 線框 5 透視 6 爆炸 7 開啟⋯；看圖只顯示開啟⋯。窄時照 [6,5,4,0,1,2,3,7] 塞，放不下的進「⋯」（＝右鍵選單），爆炸一定留。
- 透視：零件透明 0.3、不寫深度、邊線最後畫。爆炸：預設 1.2（0.1–2.5），最上層有形狀的節點算零件，方向＝零件中心離模型中心，中心距 < r×3% 不動，k＝explode×r，同向（dot>0.98）分組由內往外每片至少 0.15k，動畫 0.35 秒。
- 資訊行：「X × Y × Z mm   N 個零件   M 面」（沒單位寫「（檔案單位）」；≥100 用 %.1f 其他 %.3g）；載入中「正在開啟 X⋯」；空「把 3D 檔案拖進來，或按「開啟⋯」」。
- o42m 材質：灰 0.74/0.66/0.80/0.60 循環、高光白 0.25；邊線白 0.08 不受光。
- 自動重載：0.25 秒輪詢大小／時間，穩定 0.5 秒才重載，保留鏡頭與開關；讀失敗留舊畫面並加「（檔案更新了但讀不了，先顯示上一版）」。

## 4. FreeCAD

- `freecadcmd [cad_to_mesh.py]`，路徑用環境變數 `O42_IN`、`O42_OUT`、`PYTHONDONTWRITEBYTECODE=1`；工作目錄＝快取資料夾；輸出全丟。腳本在 `Support/convert/cad_to_mesh.py`（`ORBIT_CONVERT_DIR` 可覆寫）。
- 快取：`%016llx.o42m`＝FNV-1a 64 of `"路徑|修改時間秒|大小|v2"`；有就不轉；先寫暫存再改名。逾時 **180 秒** kill。
- 錯誤：「這種檔案要靠 FreeCAD 轉檔，這台電腦沒裝」「轉檔失敗：{.err 前 300 字}」「轉檔中斷（超過 3 分鐘或當掉）」「FreeCAD 沒有產生結果，檔案可能損壞」；腳本自己的「檔案裡沒有可以顯示的實體或網格」「轉不出任何面」。
- o42m：第一行 UTF-8 JSON `[{"name","nv","ni","ns"},…]\n`，之後每零件依序 pos f32×nv×3、nor f32×nv×3、idx u32×ni（零件內）、seg f32×ns×3（兩兩一條邊線），小端。不足報「轉檔結果不完整」，沒換行報「轉檔結果壞掉」。

## 5. 看圖

- 像素大小；資訊「W × H   EXT」；打不開「這張圖打不開（讀不到或檔案壞掉）」。
- 等比放得下 ×0.998、置中；縮放 0.02–20；左拖平移；滾輪以游標為中心 exp(d)；雙擊回置中；使用者動過就改大小不重設。與 3D 共用 history。

## 6. 網頁面板

- 工具列 ‹ › ↻ 網址列「Chrome」「－」✕；每顆衛星一塊、再開就換網址；不和 3D 共用 history。網址：絕對 .html → 本機檔；只收 http(s) 有 host；無協定 localhost/IPv4 補 http 其他補 https（host 要有點）。重開只記 http(s)。

## 7. 拖檔

- 拖進面板：第一個被接受的副檔名（含封閉格式）在面板開，其他不管；一個都不接受 → 交給衛星視窗貼路徑。
- 貼路徑（Mac shell 跳脫；Windows 版沿用 SatWindow.Quote 雙引號），多個用空白連、最後補一個空白；經過時外框亮強調色。
- drop.log：`MM-dd HH:mm:ss.SSS {標題}：從{終端機|視窗框}拖進 N 個檔，貼上 {路徑前 200 字}`。

## 8. a405b15

浮起外框畫在 frame 外，點擊穿透到別顆；點 ‹ › 後焦點留在終端機，← 進 pty。Windows：點擊範圍要等於畫的範圍；點換檔後焦點交給面板。

## Windows 先後

一定要有：orbit 3d（open/replace/close、選衛星）、系列判斷、面板版面與 history、3D 基本（stl/obj/ply/glb/gltf、正交、四視角、滑鼠、zUp、資訊、錯誤、封閉格式）、FreeCAD＋o42m、看圖、拖檔分流、點 ‹ › 後焦點、深淺色。
可以晚點：透視、爆炸、「⋯」收合、右鍵選單的檔案總管／拷貝路徑、選零件、自動重載、重開 App 開回面板、Blender（fbx/blend）、網頁面板外開鈕、DropCopy。
