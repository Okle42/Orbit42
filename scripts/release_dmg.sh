#!/bin/zsh
# 對外下載版：組包 → Developer ID 簽章（hardened runtime）→ Apple 公證 → staple → DMG（DMG 也簽、也公證、也 staple）
#   scripts/release_dmg.sh                 # 完整流程，產出 dist/Orbit42-<版本>.dmg
#   scripts/release_dmg.sh --no-notarize   # 只簽不公證（先看簽章對不對；這種 DMG 別人打開會被 Gatekeeper 擋）
# 不會安裝到 ~/Applications、不會重開 App、不會 push、不會發 Release（那些是 build_app.sh／restart_app.sh／gh release 的事）
# 第一次用要準備兩件事（只在這台 Mac 做一次）：
#   1. 鑰匙圈裡有「Developer ID Application: …」憑證（security find-identity -v -p codesigning 看得到）
#   2. 公證帳密存進鑰匙圈，名字 orbit42-notary（ORBIT_NOTARY_PROFILE 可換）：
#        xcrun notarytool store-credentials orbit42-notary --key <AuthKey_XXXX.p8> --key-id <XXXX> --issuer <issuer-uuid>
# 簽章時鑰匙圈可能跳出要登入密碼的視窗（codesign 要用私鑰）：按「永遠允許」之後就不會再問
# 11-29 T1129212158-2
set -euo pipefail
cd "${0:A:h}/.."
NOTARIZE=1
[[ "${1:-}" == "--no-notarize" ]] && NOTARIZE=0
PROFILE="${ORBIT_NOTARY_PROFILE:-orbit42-notary}"
VER=$(/usr/bin/plutil -extract CFBundleShortVersionString raw Support/Info.plist)
OUT="dist"; APP="$OUT/Orbit42.app"; DMG="$OUT/Orbit42-$VER.dmg"
log() { echo "▸ $(date '+%H:%M:%S') $*"; }

# 0. 只從乾淨、已推上去的 commit 出包：不然下載版對不上 GitHub 上的原始碼
[[ -z "$(git status --porcelain --untracked-files=no)" ]] || { echo "錯誤：有還沒 commit 的改動，下載版會對不上原始碼" >&2; exit 2; }
if [[ -z "${ORBIT_RELEASE_ANY_COMMIT:-}" ]]; then
  git fetch -q origin
  git merge-base --is-ancestor HEAD origin/main || { echo "錯誤：HEAD $(git rev-parse --short HEAD) 不在 origin/main 裡（先併進 main 推上去；試做可設 ORBIT_RELEASE_ANY_COMMIT=1）" >&2; exit 2; }
fi
ID=$(security find-identity -v -p codesigning | awk -F'"' '/Developer ID Application/ {print $2; exit}')
[[ -n "$ID" ]] || { echo "錯誤：鑰匙圈裡沒有 Developer ID Application 憑證（見檔頭說明）" >&2; exit 2; }
if (( NOTARIZE )); then
  xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 || { echo "錯誤：鑰匙圈沒有公證帳密 $PROFILE（見檔頭說明）" >&2; exit 2; }
fi

# 1. 組包：Apple 晶片＋Intel 通用版
log "組包 $VER（$(git rev-parse --short HEAD)）"
rm -rf "$OUT"; mkdir -p "$OUT"
ORBIT_ARCHS="${ORBIT_ARCHS-arm64 x86_64}" scripts/assemble_app.sh "$APP"
# 去掉除錯符號：通用版（多架構）建置會在符號表留下 .o 檔和原始碼資料夾的路徑（534 處，strings 看不到、grep 看得到），
# 正式 App 本來就該去掉（Xcode Archive 也會），執行檔也從 21MB 變 13MB。要在簽章前做，簽完再改會壞掉簽章
# 12-04：風扇守門員 orbit-cool（P2）也是同一次建置出來的，一樣要去掉（不然出包前的本機路徑檢查會擋）
# 12-06 T1206221617 ②：orbit-web 是 zsh script，沒有符號表可去（strip 會失敗），所以不在這個迴圈；簽章在下面另外處理
for b in Orbit42 orbit-cool orbit; do   # 12-06 orbit：下載版也帶 orbit 指令（狀態列用）
 [[ -f "$APP/Contents/MacOS/$b" ]] && strip -S -x "$APP/Contents/MacOS/$b"; done
# 匿名使用統計的收件網址只放進下載版（自己編的版本不送）：telemetry/deploy.py 部署後寫在 telemetry-admin.json
TADMIN="$HOME/Library/Application Support/Orbit42/telemetry-admin.json"
if [[ -f "$TADMIN" ]]; then
  TURL=$(/usr/bin/python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["url"]+"/v1/ping")' "$TADMIN")
  /usr/bin/plutil -replace OrbitTelemetryURL -string "$TURL" "$APP/Contents/Info.plist"; log "使用統計收件：$TURL"
else
  echo "注意：還沒部署使用統計（$TADMIN 不存在）⇒ 這包不會回報使用率" >&2
fi
# 出包前掃一次：執行檔、網頁、Info.plist 不可以有這台 Mac 的使用者路徑
if LC_ALL=C grep -rlF "$HOME/" "$APP" >/dev/null 2>&1; then echo "錯誤：包裡還有本機路徑 $HOME/：" >&2; LC_ALL=C grep -rlF "$HOME/" "$APP" >&2; exit 5; fi

# 2. 簽章：hardened runtime＋時間戳記＋Support/Orbit42.entitlements；包裡每個 Mach-O 都要簽（由內而外）
log "簽章：$ID"
find "$APP/Contents" -type f -perm +111 ! -path "*/MacOS/Orbit42" -print0 | while IFS= read -r -d '' f; do
  # 12-03 風扇守門員 orbit-cool 帶固定 identifier（跟 build_app.sh 一致）
  ident=(); [[ "${f:t}" == orbit-cool ]] && ident=(--identifier ai.okle42.orbit42.coolguard)
  file -b "$f" | grep -q 'Mach-O' && codesign -f --timestamp --options runtime "${ident[@]}" -s "$ID" "$f"
done
# 12-06 T1206221617 ②：Contents/MacOS 裡的 script（orbit-web）也要簽，不然 --verify --strict --deep 報「not signed at all」、公證也不會過
for f in "$APP/Contents/MacOS/orbit-web"; do
  [[ -f "$f" ]] && codesign -f --timestamp --options runtime --identifier ai.okle42.orbit42.web -s "$ID" "$f"
done
codesign -f --timestamp --options runtime --entitlements Support/Orbit42.entitlements \
  --identifier ai.okle42.orbit42 -s "$ID" "$APP"
codesign --verify --strict --deep -vv "$APP"

notarize() {   # $1 = 要送的檔（zip 或 dmg）
  log "送 Apple 公證：${1:t}（可能排隊幾分鐘到幾小時）"
  local res; res=$(xcrun notarytool submit "$1" --keychain-profile "$PROFILE" --wait --output-format json)
  echo "$res"
  local id=$(echo "$res" | /usr/bin/python3 -I -c 'import json,sys;print(json.load(sys.stdin).get("id",""))')
  local st=$(echo "$res" | /usr/bin/python3 -I -c 'import json,sys;print(json.load(sys.stdin).get("status",""))')
  if [[ "$st" != "Accepted" ]]; then
    echo "公證沒過（$st），Apple 的說明：" >&2
    [[ -n "$id" ]] && xcrun notarytool log "$id" --keychain-profile "$PROFILE" >&2
    exit 4
  fi
}

# 3. App 本身公證＋staple（拖到「應用程式」後離線第一次打開也不用上網查）
if (( NOTARIZE )); then
  /usr/bin/ditto -c -k --keepParent "$APP" "$OUT/Orbit42-notarize.zip"
  notarize "$OUT/Orbit42-notarize.zip"
  rm -f "$OUT/Orbit42-notarize.zip"
  xcrun stapler staple "$APP"
fi

# 4. DMG：App＋「應用程式」捷徑，拖過去就裝好
log "做 DMG"
STAGE="$OUT/dmg"; mkdir -p "$STAGE"
/usr/bin/ditto "$APP" "$STAGE/Orbit42.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Orbit42 $VER" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
codesign -f --timestamp -s "$ID" "$DMG"
if (( NOTARIZE )); then
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  # 5. 用 Gatekeeper 的角度驗一次
  spctl -a -vvv -t open --context context:primary-signature "$DMG"
  spctl -a -vvv -t exec "$APP"
fi
shasum -a 256 "$DMG" | tee "$DMG.sha256"
log "完成：$DMG"
