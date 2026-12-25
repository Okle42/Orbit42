# Orbit42 iPhone App

連到 Mac 上的 Orbit42：看球體、操作衛星的終端機（點一下＝點擊、上下滑＝捲動、右上鍵盤鈕打字、太陽／月亮切深淺）、回答答案卡。App 內建 Tailscale，不用另外開 Tailscale App。

## 建置
1. TailscaleKit（23 MB，不放進 git）：
   ```bash
   git clone https://github.com/tailscale/libtailscale ~/github-repos/_vendor/libtailscale
   cd ~/github-repos/_vendor/libtailscale/swift && make ios      # 要 Go
   mkdir -p ~/github-repos/Orbit42/ios/Frameworks
   cp -R build/Build/Products/Release-iphoneos/TailscaleKit.framework ~/github-repos/Orbit42/ios/Frameworks/
   ```
2. `cd ios && xcodegen`，用 Xcode 打開 Orbit42Phone.xcodeproj

## 第一次使用
1. App 上方「Tailscale」那格按「登入」，用 okle42.ai 帳號登入（之後會記住）
2. Mac 上連點兩下桌面的「Orbit42 手機配對」（或跑 scripts/phone_pair.sh），用 App 掃 QR code

## 拍板、群組討論、通知（12-25）
- 「拍板」分頁：等你決定的事一張一張排，建議的最大；按下去 5 秒內可以復原。資料是 Mac 的 `/api/board`、`/api/meets`。
- 群組討論：右上角開，選 2–3 位組員；每人講一次、互相回應一次，秘書收尾成一張拍板卡（Mac 端 `Engine/Sources/Orbit42Core/Meeting.swift`）。
- 通知：Mac 直接送 Apple 推播，題目 20 秒沒人答才送。要先：
  1. Apple 開發者網站 › Keys 建一把有 Apple Push Notifications service 的金鑰，下載 `.p8`（只能下載一次）
  2. App ID `ai.okle42.orbit42.phone` 打開 Push Notifications
  3. 在 Mac 的終端機（要本人跑）：`orbit push setup --key <下載的 .p8> --key-id <Key ID>`
  4. 手機打開 App、允許通知就會登記；`orbit push status` 看得到幾支
