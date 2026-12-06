#!/bin/zsh
# 組出 Orbit42.app（不簽章、不安裝）：swift build release → 放執行檔、Info.plist、圖示、網頁、轉檔腳本
#   scripts/assemble_app.sh <輸出.app>
#   ORBIT_ARCHS="arm64 x86_64" scripts/assemble_app.sh dist/Orbit42.app   # 發佈用：Apple 晶片＋Intel 通用版
# 11-29 從 build_app.sh 抽出來（T1129212158-2）：本機安裝（build_app.sh）和對外下載版（release_dmg.sh）用同一套步驟，包出來的內容不會分岔
set -euo pipefail
cd "${0:A:h}/.."
TMP="${1:?用法：scripts/assemble_app.sh <輸出.app>}"
ARCH_FLAGS=()   # 架構＋編譯旗標（名字沿用）
for a in ${=ORBIT_ARCHS:-}; do ARCH_FLAGS+=(--arch "$a"); done
# 11-29：#filePath 的原始碼資料夾備援改成只在 debug 編（-file-prefix-map 實測對 #filePath 沒效），release 執行檔不帶本機路徑；release_dmg.sh 出包前仍會掃一次
swift build -c release "${ARCH_FLAGS[@]}"
BIN="$(swift build -c release "${ARCH_FLAGS[@]}" --show-bin-path)"
SW="Engine"   # 引擎和球體網頁都在這個 repo（2026-11-24 起不再抓 Orbit42）
rm -rf "$TMP"; mkdir -p "$TMP/Contents/MacOS" "$TMP/Contents/Resources"
cp "$BIN/Orbit42" "$TMP/Contents/MacOS/Orbit42"
# 12-03 cool42 併進（P2）：風扇守門員執行檔＋LaunchDaemon plist（App 用 SMAppService.daemon 註冊，CoolGuardService.swift）
cp "$BIN/orbit-cool" "$TMP/Contents/MacOS/orbit-cool"
# 12-06 下載版也要有 orbit 指令（Claude 衛星的狀態列 `orbit statusline` 用；以前只有 build_app.sh 會裝到 ~/Library/Application Support/Orbit42/bin，
# 拖進「應用程式」的人沒有 ⇒ 阿陞筆電流量表出不來）
cp "$BIN/orbit" "$TMP/Contents/MacOS/orbit"
# 12-06 T1206221617 ②：衛星裡的 AI 操作網頁的 orbit-web（zsh script）也帶著；App 第一次開會跟 orbit 一起裝進 bin/（CLIInstall.swift）
cp scripts/orbit-web "$TMP/Contents/MacOS/orbit-web"; chmod 755 "$TMP/Contents/MacOS/orbit-web"
mkdir -p "$TMP/Contents/Library/LaunchDaemons"
cp Support/ai.okle42.orbit42.coolguard.plist "$TMP/Contents/Library/LaunchDaemons/"
cp Support/Info.plist "$TMP/Contents/Info.plist"
# 11-28 記下這包是哪個 commit：組員問「要不要裝 xxx」而裝著的版本已經含它 ⇒ 看板自動撤題（StaleAsks.swift）
/usr/bin/plutil -replace OrbitGitCommit -string "$(git rev-parse HEAD)" "$TMP/Contents/Info.plist"
# 11-26 Orbit42 帳號（Google 登入）的金鑰和用戶端 ID 不進 repo：打包時從本機檔讀進 Info.plist
#   檔案：~/Library/Application Support/Orbit42/secrets.plist（ORBIT_SECRETS 可換路徑），要有 OrbitFirebaseAPIKey、OrbitGoogleClientID 兩個字串
#   沒有這個檔：照樣打包，但會清楚說明；App 的帳號頁會顯示「這版還沒設定 Google 登入」
SECRETS="${ORBIT_SECRETS:-$HOME/Library/Application Support/Orbit42/secrets.plist}"
if [[ -f "$SECRETS" ]]; then
  for k in OrbitFirebaseAPIKey OrbitGoogleClientID; do
    v=$(/usr/bin/plutil -extract "$k" raw "$SECRETS" 2>/dev/null) || { echo "錯誤：$SECRETS 少了 $k" >&2; exit 1; }
    /usr/bin/plutil -replace "$k" -string "$v" "$TMP/Contents/Info.plist"
  done
  echo "已從 $SECRETS 帶入 Google 登入設定"
else
  echo "注意：找不到 $SECRETS ⇒ 這版沒有 Google 登入（帳號頁會顯示「還沒設定」）。要開：建這個檔放 OrbitFirebaseAPIKey、OrbitGoogleClientID" >&2
fi
# 11-24 圖示分深淺色：assets/Orbit42.icon（Icon Composer 格式，含深色外觀）用 actool 編成 Assets.car＋舊系統用的 Orbit42.icns
xcrun actool "$PWD/assets/Orbit42.icon" --compile "$TMP/Contents/Resources" --platform macosx --minimum-deployment-target 13.0 \
  --app-icon Orbit42 --output-partial-info-plist "$TMP.icon.plist" --output-format human-readable-text >/dev/null
rm -f "$TMP.icon.plist"
cp assets/Orbit42-dark.png assets/Orbit42-light.png "$TMP/Contents/Resources/"      # App 開著時 Dock 圖示跟著深淺色換（DockIcon.swift）
rsync -a --exclude .DS_Store Web/ "$TMP/Contents/Resources/OrbitWeb/"                      # login + satellite terminals
rsync -a --exclude bench --exclude office.html --exclude office.js --exclude office.css --exclude office-w6.js --exclude kit.js --exclude demo-data.js --exclude scene/ --exclude ui/ --exclude .DS_Store --exclude '*.md' "$SW/windows/Orbit42.Engine.Win/Board/Web/" "$TMP/Contents/Resources/Web/"   # the full sphere
mkdir -p "$TMP/Contents/Resources/convert"; cp Support/convert/*.py "$TMP/Contents/Resources/convert/"      # 3D 檔案轉檔
cp "$SW/scripts/flow_audit.py" "$TMP/Contents/Resources/flow_audit.py"
