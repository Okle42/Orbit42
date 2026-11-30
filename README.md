# Orbit42

**One sphere, many AI brains.** Sign in with the AI accounts you already have — Claude, ChatGPT, Antigravity — and every AI worker becomes a satellite orbiting the sphere. Click a satellite and its real terminal opens right next to it. No more hunting through a dozen terminal windows.

Part of the **42 series** by [Okle42](https://github.com/Okle42) · [繁體中文說明](README.zh-TW.md)

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-sphere-dark.png"><img src="docs/images/orbit42-sphere-light.png" alt="Orbit42: AI workers orbiting the sphere, with the New satellite menu open (Claude / Antigravity / ChatGPT)" width="900"></picture>
</p>

## Download and install

1. Download **Orbit42-&lt;version&gt;.dmg** from the [latest release](https://github.com/Okle42/Orbit42/releases/latest).
2. Open the DMG and drag **Orbit42** onto **Applications**.
3. Open Orbit42 from Applications. The app is signed with a Developer ID and notarized by Apple, so macOS opens it without a warning.
4. On the sign-in screen, sign in to at least one AI provider. Each one uses that provider's official CLI, which must be installed first:

| Satellite | CLI it runs | Install |
|---|---|---|
| Claude | Claude Code (`claude`) | [claude.com/claude-code](https://claude.com/claude-code) |
| ChatGPT | OpenAI Codex CLI (`codex`) | [github.com/openai/codex](https://github.com/openai/codex) |
| Antigravity | Google Antigravity CLI (`agy`) | [antigravity.google](https://antigravity.google) |

5. Optional: **Sign in with Google** for an Orbit42 account, so your plan follows you between Macs.
6. Click **＋ New satellite** and pick a provider.

Requires macOS 14 (Sonoma) or later, on Apple silicon or Intel. The web panel inside a satellite needs Google Chrome.

> [!NOTE]
> The interface is in Traditional Chinese for now; English is planned.

> [!IMPORTANT]
> **Source-available, not open source.** Read it and try it for personal use; no commercial use or redistribution. See [LICENSE](LICENSE).

## At a glance

| | |
|---|---|
| 🛰️ **Satellites** | Each AI worker is a satellite. Busy ones glow and orbit faster; idle ones drift. |
| 🖥️ **Real terminals** | Click a satellite and its terminal slides in — exactly what the agent shows in a normal terminal. |
| 🔑 **Your accounts** | Runs each provider's official CLI, so sign-in, limits and updates stay theirs. Orbit42 never sees your keys. |
| 🧠 **Three brains** | Claude, ChatGPT and Antigravity satellites show their status on the sphere and resume the same conversation after a restart. |
| 🌙 **Background sessions** | Pull in Claude Code sessions already running in the background; closing the view leaves them running. |
| 📱 **iPhone** | Pair the iPhone app to watch and type into the same satellites from your phone. |

## Click a satellite, get its terminal

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-terminal-dark.png"><img src="docs/images/orbit42-terminal-light.png" alt="A satellite's terminal open beside the sphere, showing a Claude Code session fixing a layout bug and running tests" width="900"></picture>
</p>

The sphere slides aside and the satellite's terminal opens on the right. **Collapse** hides the terminal while the satellite keeps working; **End** stops it (a pulled-in background session is only detached, never killed).

## Open 3D models right in Orbit42

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-3d-dark.png"><img src="docs/images/orbit42-3d-light.png" alt="A satellite with a 3D panel on top: a demo ringed-planet model with Isometric / Front / Right / Top / Wireframe buttons and its size and face count, and below it the Claude Code terminal that made the model and opened it with orbit3d" width="900"></picture>
</p>

Press <kbd>⌘O</kbd> (or drop a file) to open STL, OBJ, PLY, USDZ and more in a small 3D window with the same title bar as a terminal. It can also open inside a satellite, so an agent's 3D output shows up next to its terminal.

## A real Chrome inside a satellite

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/images/orbit42-web-dark.png"><img src="docs/images/orbit42-web-light.png" alt="A satellite with a Chrome page on top (a demo pricing page served on localhost) and below it the Claude Code terminal that fixed the page and opened the preview" width="900"></picture>
</p>

A satellite can open a web page above its terminal — a real Chrome running headless in the background, so the agent's preview sits right where it is working. It uses its own Chrome profile, separate from your everyday browser, and opens no network port.

## How it works

```mermaid
flowchart LR
  you([You]) --> sphere["Orbit42 sphere<br/>(macOS app)"]
  sphere --> s1["Satellite<br/>claude"]
  sphere --> s2["Satellite<br/>codex"]
  sphere --> s3["Satellite<br/>agy"]
  sphere -. attach .-> bg["Background<br/>Claude session"]
  s1 --> p1[(Anthropic account)]
  s2 --> p2[(OpenAI account)]
  s3 --> p3[(Google account)]
  bg --> p1
```

- **Your brain, your account.** Orbit42 doesn't ship its own AI. Each satellite runs the provider's official agent — Claude Code (`claude`), OpenAI Codex CLI (`codex`), Google Antigravity CLI (`agy`) — so sign-in, tools, limits and updates are the provider's own.
- **Satellites are real terminals.** Each one is a pseudo-terminal rendered with [xterm.js](https://xtermjs.org).
- **Background sessions too.** Running Claude Code background sessions can be pulled in as satellites (`claude attach`).
- **Engine.** Session state, usage, audits and the sphere live in [`Engine/`](Engine/).

## Anonymous usage statistics

Orbit42 sends one small, anonymous report **at most once a day**, so we can see how many people use it. It contains exactly:

| Field | Example |
|---|---|
| Random install ID (made on first launch, not tied to any account) | `3f2c…-…` |
| Orbit42 version | `0.2` |
| macOS version | `15.4` |
| Apple silicon or Intel | `arm64` |
| How many Claude / ChatGPT / Antigravity satellites you opened that day | `3 / 1 / 0` |
| How many times each feature was used that day (feature names and counts only) | `card.answer.mac 5`, `err.attach 1` |

**Crash and error reports** (a separate switch): if Orbit42 crashes, the next launch sends the crash type and where in the code it happened (function names), with your user name, home folder and email replaced first. **Report a problem…** in the menu (回報問題…) lets you send us a note yourself; you see the full content before it is sent.

It does **not** send your accounts, email, file paths, satellite names or anything you type, and the server does not store IP addresses. Orbit42 tells you about this the first time it opens; turn it off at any time by unchecking **Orbit42 menu → Send anonymous usage statistics** (the menu item is in Chinese: 傳送匿名使用統計); crash reports have their own item (傳送當機與錯誤回報). The receiving code is in [`telemetry/`](telemetry/). Builds you compile yourself send nothing.

## Roadmap

| Stage | What | |
|---|---|---|
| S1 | Sphere + "New satellite" + a real terminal per satellite | ✓ |
| S2 | Brain adapters: status and resume for Claude, ChatGPT (Codex) and Antigravity | ✓ |
| S3 | First-run sign-in with each provider's official login; Orbit42 account with Google | ✓ |
| S4 | Usage per provider, built-in throttle gate and fan guard (from [cool42](https://github.com/Okle42/cool42)) | ◀ next |
| S5 | Fully standalone: everything you need in Orbit42 alone | |

## Build from source

Requires macOS 14+, Swift 6, and at least one provider CLI installed (e.g. Claude Code).

```bash
swift build
.build/debug/Orbit42
```

Everyday scripts (in `scripts/`):

| Script | What it does |
|---|---|
| `scripts/build_app.sh` | Release build → `~/Applications/Orbit42.app` (+ Desktop shortcut) |
| `scripts/restart_app.sh "reason"` | Quit and reopen the installed app (log: `~/Library/Logs/Orbit42/restart.log`) |
| `scripts/release_dmg.sh` | Signed, notarized download build → `dist/Orbit42-<version>.dmg` (needs a Developer ID certificate) |
| `scripts/phone_pair.sh` | Show the QR code / URL for pairing the iPhone app (`ios/`, see `ios/README.md`) |

The engine and the sphere are in `Engine/`; no other repo is needed.

## Credits

[xterm.js](https://github.com/xtermjs/xterm.js) (MIT) and [three.js](https://github.com/mrdoob/three.js) (MIT) are vendored under `Web/vendor/` with their licenses. Screenshots use demo data.

## License

Source-available, **not open source** — © 2026 Okle42. You may read the code and run it for personal, non-commercial evaluation; commercial use, modification and redistribution are not permitted without written permission. See [LICENSE](LICENSE).
