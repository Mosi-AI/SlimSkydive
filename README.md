<div align="center">

<img src="docs/assets/logo.png" width="96" height="96" alt="SlimSkydive Logo" />

# SlimSkydive

**A native Swift 6 real-time desktop co-pilot for macOS.**

Voice-first, sub-second, primary-display isolated, and engineered without app-specific hacks.

[![Platform](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square)](#quick-start)
[![Swift](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?style=flat-square)](#architecture)
[![Website](https://img.shields.io/badge/Live%20Site-Demo%20%26%20Videos-24DBB8?style=flat-square)](https://mosi-ai.github.io/SlimSkydive/)
[![Release](https://img.shields.io/badge/Release-v0.9.0-2563EB?style=flat-square)](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.0)
[![Latency](https://img.shields.io/badge/E2E%20Latency-660--930ms-10B981?style=flat-square)](#performance)
[![Checks](https://img.shields.io/badge/SlimSkydiveChecks-101%20Passed-059669?style=flat-square)](#build-from-source)
[![License](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

**English** · [简体中文](README.zh-CN.md)

[Live Site & Video Demos](https://mosi-ai.github.io/SlimSkydive/#demos) · [Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.0) · [Architecture](ARCHITECTURE.md) · [Research Notes](docs/RESEARCH.md) · [Quick Start](#quick-start)

</div>

---

`SlimSkydive` is a native **Swift 6 (Strict Concurrency)** real-time multimodal desktop assistant built from the ground up for macOS. Start one session and it listens continuously, observes your primary display at 30 fps, fuses the Accessibility tree with on-device Apple Neural Engine vision, operates apps alongside you, and yields instantaneously when you speak over it, change your mind, or grab the mouse.

### Design Principles

- **Zero Case-Specific Hacks** — No hardcoded per-app or per-website patches. Perception, targeting, typing, scrolling, and verification rely strictly on OS window-server and visual invariants.
- **Primary-Display Invariant** — On multi-monitor setups, capture and synthetic pointer injection are strictly confined to the Mac primary display (`CGMainDisplayID`). Secondary monitors stay untouched.
- **Frozen-Core Reliability** — A pure, AppKit-free core (`SlimSkydiveCore`) is guarded by **101 deterministic regression checks (`FROZEN-A ~ FROZEN-X`)** that only grow over time.

---

## Contents

- [Preview](#preview)
- [Capabilities](#capabilities)
- [Architecture](#architecture)
- [Key Engineering Highlights](#key-engineering-highlights)
- [Performance](#performance)
- [Quick Start](#quick-start)
- [Usage & Safety Controls](#usage--safety-controls)
- [WebRTC Boundary & Roadmap](#webrtc-boundary--roadmap)
- [License](#license)

---

## Preview

> **Watch all 4 full 1080p 60 fps demo recordings** (Shell Game Lv 1 & Lv 2, Chrome & arXiv PDF, VS Code) on the **[Live Project Site](https://mosi-ai.github.io/SlimSkydive/#demos)**.

<div align="center">

**Dynamic Capsule** — collapses to a `436×40pt` click-through pill during live voice sessions

<img src="docs/assets/dynamic-capsule.png" width="436" alt="SlimSkydive Dynamic Capsule" />

<br/><br/>

**Floating Control Bar** — steady non-full-duplex default, opt-in experimental duplex toggle, and live mode selector

<img src="docs/assets/hud-panel.jpg" width="680" alt="SlimSkydive Floating Control Bar" />

<br/><br/>

**Real-Time Trace & Latency Inspector (`⌘D`)** — per-stage waterfall, prompt/frame preview, and raw SSE output

<img src="docs/assets/debug-panel.jpg" width="760" alt="SlimSkydive Trace and Latency Inspector" />

</div>

---

## Capabilities

| Area | What It Does |
|---|---|
| **Real-Time Display Perception** | `ScreenCaptureKit` captures the primary display (`CGMainDisplayID`) at **30 fps** (local **`1344×756`**), excludes the assistant's own HUD/overlays at the compositor level, filters idle jitter via `32×18` luma signatures, and retains a **`30s` / `560` changed-frame (`960` total)** zero-copy CoW ring buffer. |
| **Hybrid Dual-Mode UI Sensing** | **Native / Web / IDE windows**: content-first Accessibility traversal, live WindowServer Z-order occlusion culling, and `AXUnknown` custom-control recovery.<br/>**Canvas / Self-drawn apps** (Qt, DirectUI, Flutter, `<canvas>`, WebGL, games): parallel **Apple Neural Engine (`Vision`)** hardware-ROI OCR (including `.sparseInterior` fallback) with IoU deduplication. |
| **3-Channel Targeting (`ClickChannel`)** | Unified resolution path: `AXUIElement` (2D CSG largest-free-surface solver + hit-ownership check + `invoke_menu`) → `Vision OCR` → zoomed high-res ROI coordinate click. Uploaded frames align to `28×28` ViT patches (**`1064×588`**) with `0..1000` edge rulers and a last-pointer `⊕` reticle. |
| **30 fps Temporal Tracking & Safety Gate** | `TemporalObserver` runs per-X-band **2×2 regularized Lucas-Kanade optical flow** to separate vertical lifts from lateral/arc swaps, paired with dual-scale template tracking and clean resting-frame `±18px` re-anchoring. `TemporalEpistemicGate` hard-blocks blind clicks on unverified automated watch turns. |
| **Streaming Speech & Cross-Modal Grounding** | Uses macOS 26+ native **`SpeechAnalyzer` / `SpeechDetector`** (with `SFSpeechRecognizer` fallback), dynamic screen/app hotword injection, and `EntityGrounder` phonetic anchoring. **Defaults to steady non-full-duplex mode**, with experimental full-duplex available as an explicit opt-in toggle. |
| **Memory-Native Multi-Turn Execution** | Maintains genuine multi-turn `messages[]` history (retaining only a `672×378` thumbnail on turn `N - 1`), separates read-only vs. mutating tools, returns immutable semantic receipts plus `UIElementDelta`, supports `clearFirst` re-typing, dual-layer IME-immune text input, and phased trackpad scrolling. |
| **Non-Intrusive HUD & Guardrails** | Collapses into a `436×40pt` top Dynamic Capsule during voice sessions (click-through during actions). Normal actions flow automatically; password fields are hard-refused; payments, deletions, sends, and risky commands require confirmation (GUI or voice). Double-tap `Esc` stops everything in `0ms`. |
| **Multi-Provider Router & Trace View** | Defaults to **DeepSeek V4.1 Flash (`deepseek-flash` SSE)**, and supports Codex persistent daemon, OpenAI Responses WS, Anthropic Claude, Google Gemini, Ollama local VLMs, and any OpenAI-compatible endpoint. Includes a `⌘D` live latency/prompt/frame inspector. |

---

## Architecture

### High-Level Overview

```mermaid
flowchart LR
    User["User (Voice / Mouse / Double Esc)"]
    Screen["Mac Primary Display (CGMainDisplayID)"]
    Perceive["Hybrid Perception & Temporal Tracking"]
    Agent["Multi-Turn Memory & Model Inference"]
    Safety["Safety & Epistemic Gate"]
    Act["Desktop Execution & HUD Feedback"]

    User -->|"Voice intent"| Agent
    User -->|"0ms stop / interrupt / takeover"| Safety
    Screen -->|"30 fps frames + AX tree"| Perceive
    Perceive -->|"SoM frame / controls / tracks"| Agent
    Agent -->|"Action plan"| Safety
    Safety -->|"Approved"| Act
    Act -->|"Pointer / keys / scroll"| Screen
    Act -->|"Status / visual overlay"| User
```

### Detailed Dataflow & Control Loop

```mermaid
flowchart TB
    subgraph Input["1. Input & Capture"]
        Mic["AVAudioEngine Mic Stream"] --> Voice["VoiceStream (SpeechAnalyzer / Word-Confirm Barge-in / EntityGrounder)"]
        Display["Mac Primary Display (CGMainDisplayID)"] --> SCK["PrimaryScreenStream (30 fps / 32x18 Luma / 30s CoW Ring)"]
        Phys["Physical Input / Double Esc"] --> Arbiter["InputArbiter (Synthetic-Event Filter)"]
    end

    subgraph Perception["2. Hybrid Perception & Temporal Engine"]
        AX["AXInspector (Z-Order Culling / 2D CSG)"]
        Vision["VisionPerception (ANE ROI / .sparseInterior OCR)"]
        Cache["WorldStateCache + ClickChannel (Versioned #ID Handles)"]
        SoM["SoMAnnotator (1064x588 / #ID / Rulers / Reticle)"]
        Temporal["TemporalObserver (2x2 Lucas-Kanade Flow / Dual-Scale Tracker)"]
    end

    subgraph Brain["3. Orchestration, Memory & Inference"]
        Session["SessionController (messages[] / UIElementDelta / AUTO_REARM)"]
        SM["TurnStateMachine (Dead Actions / LOOP_GUARD / Cycle Reset)"]
        Router["ModelRouter (DeepSeek SSE Early-Stop / Codex / OpenAI WS / Claude / Gemini / Ollama)"]
    end

    subgraph Exec["4. Safety Gates & Execution"]
        Policy["SafetyPolicy (Auto / Password Refuse / Risk Prompt)"]
        Epistemic["TemporalEpistemicGate (Blind-Click Blocker)"]
        Gate["ActionGate (Atomic Execution & Preemption)"]
        Actuator["DesktopActuator (CGEvent / Transactional Input / Phased Scroll)"]
        HUD["Dynamic Capsule HUD + CanopyOverlay (Click-Through)"]
        Debug["DebugPanelView (Cmd+D Trace Inspector)"]
    end

    Display --> AX
    SCK --> Vision
    SCK --> Temporal
    AX --> Cache
    Vision --> Cache
    Cache --> SoM
    SoM -->|"Frame + #ID table"| Session
    Temporal -->|"Causal watermark / end tracks"| Session
    Voice -->|"ASR text / hotword grounding"| Session
    Session <--> SM
    Session <-->|"1064x588 frame + N-1 thumb / SSE JSON"| Router
    Session --> Policy
    Session --> Epistemic
    Temporal --> Epistemic
    Policy --> Gate
    Epistemic --> Gate
    Voice -->|"Phase-1 Freeze / stop words"| Gate
    Arbiter -->|"0ms stop / manual takeover"| Gate
    Gate --> Actuator
    Gate --> HUD
    Actuator -->|"Drive primary display"| Display
    Session --> Debug
```

### Module Layout

```text
SlimSkydive/
├── .github/workflows/release.yml  # macOS arm64 CI (release SlimSkydiveChecks) & .dmg/.zip release pipeline
├── Package.swift                  # Swift 6.0 manifest (SlimSkydiveCore / SlimSkydive / SlimSkydiveChecks)
├── ARCHITECTURE.md                # Deep-dive system & real-time control architecture
├── Resources/Info.plist           # Bundle metadata & macOS TCC usage descriptions
├── Sources/
│   ├── SlimSkydiveCore/                 # Zero-AppKit core: Geometry, 2D CSG, ClickChannel, TemporalObservation, Actions, ControlGate, PromptBuilder, TurnStateMachine
│   ├── SlimSkydive/                # Native macOS host: ScreenStream, WorldStateCache, AX/Vision, TemporalObserver, SoM, Voice, ModelRouter, Actuator, HUD, Debug
│   └── SlimSkydiveChecks/               # 101 headless regression & FROZEN-A..X contract checks
├── docs/
│   ├── assets/                    # logo.png & UI preview screenshots
│   └── RESEARCH.md                # Comparative desktop-agent research notes
└── scripts/                       # build-app.sh (release build/sign/pack) & icon.swift
```

---

## Key Engineering Highlights

1. **Fast SSE Inference & Protocol Resilience** — Warms TLS connections on session start, uses `deepseek-flash` with `thinking: disabled` and a compact null-free JSON contract (`~25–35` output tokens/turn). Incremental balanced-brace SSE early-stop cuts trailing token latency, fast structured continuations stay at `.none` effort for sub-second TTFT, and empty upstream responses with `effort != .none` automatically retry once at `ReasoningEffort.none`.
2. **Memory-Native Multi-Turn Context (`v0.9`)** — Keeps genuine multi-turn `messages[]` state with Option-A visual retention (only turn `N - 1` keeps a `672×378` thumbnail; older frames are stripped automatically). Read-only and mutating tools are separated, emitting immutable semantic action receipts and `UIElementDelta` diffs, with `clearFirst` support for single-line inputs including `<textarea rows="1">`.
3. **30 fps Causal Temporal Tracking & Epistemic Safety (`v0.9`)** — Extends `PrimaryScreenStream` to a `30s` / `560` changed-frame CoW ring buffer (`causalEpisodeFloorMs` prevents stale-frame bleed across episodes). `TemporalMotionGate` uses per-X-band **2×2 regularized Lucas-Kanade optical flow** to distinguish vertical lifts from horizontal/arc swaps, paired with dual-scale template tracking and clean resting-frame `±18px` re-anchoring. Single-round requests stop cleanly after 1 win/loss, while explicit `"watch": true` or the HUD toggle triggers `0ms` `AUTO_REARM`. `TemporalEpistemicGate` blocks unverified blind clicks, and `resetLoopHistoryForNewObservedCycle()` prevents consecutive wins on the same slot from tripping `LOOP_GUARD`.
4. **Hybrid Accessibility + ANE Vision Perception** — `AXInspector` performs WindowServer Z-order occlusion culling and extracts context menus (`AXMenu`), tab close buttons, outline rows, and `AXHelp` tooltips. On sparse-AX or `<canvas>` windows, `VisionPerception` runs hardware `regionOfInterest` OCR (with `.sparseInterior` fallback) in parallel and deduplicates via IoU so background windows never leak into `#ID`.
5. **ViT Patch Alignment & Normalized Coordinate Grounding** — Local capture stays at `1344×756` for crisp OCR while cloud uploads scale cleanly to **`1064×588`** (`38×21` `28×28` patches, saving ~33% visual tokens without padding waste). Every coordinate flows in unified `0..1000 × 0..1000` space, aided by top/left edge rulers for unmarked icons and a last-pointer `⊕` reticle for visual self-correction.
6. **Dual-Layer IME-Immune Input & Phased Scrolling** — Single-line text (`<= 160` UTF-16 units, no newlines) dispatches direct hardware Unicode events (`keyboardSetUnicodeString`, zero clipboard touch, surrogate-pair safe, bypasses CJK Pinyin IME pre-edit). Multi-line/long text uses a serialized transactional clipboard with transient marker and restore. Scrolling carries explicit direction plus full `kCGScrollPhaseBegan → Changed → Ended` phases.
7. **Steady Non-Full-Duplex Default (Opt-In Experimental Duplex)** — Defaults to non-full-duplex mode to eliminate wasted speculative calls and turn-splitting instability, using word-confirmed two-stage barge-in plus `EntityGrounder` cross-modal hotword anchoring. Experimental full-duplex (with `WorldStateCache` prewarming, `180ms` speculative preflight, and reversible clause pipelining) can be toggled manually in Settings.
8. **Closed-Loop Outcome Verification & Click-Through Capsule** — After `status: "completed"`, `LumaSignature.hasAnyLocalizedFeedback` checks for real screen change within `240ms` and triggers a review turn if nothing moved. The top Dynamic Capsule sets `ignoresMouseEvents = true` during synthetic actions so top tab bars stay unobstructed.

---

## Performance

Measured on **Apple Silicon Mac** (`1920×1080` primary display, local `1344×756`, cloud upload `1064×588`, **DeepSeek V4.1 Flash SSE**, `thinking: disabled`):

| Stage | Measured Range | Notes |
|---|---:|---|
| Voice endpoint → final ASR settle | `24 – 67 ms` | Streamed live while speaking |
| Snapshot + SoM / ruler / reticle encode | `5 – 15 ms` | CoreGraphics + CoreText + JPEG |
| AX + ANE Vision (prewarmed during speech) | **`0 ms` extra wait** | `~150–270 ms` on un-prewarmed continuations |
| Model TTFT | `220 – 573 ms` | Fast structured continuations (`~272–515 ms` warm typical) |
| Streamed JSON generation | `95 – 175 ms` | Compact null-free contract + balanced-brace early-stop |
| Model total | **`470 – 675 ms`** | TTFT + stream generation |
| Safety gate + desktop execution | `69 – 260 ms` | Hotkey `~69ms`, click `~105–150ms`, scroll/type `~140–260ms` |
| **End-to-end (speech end → action done)** | **`660 – 930 ms`** | **Sub-second real-time loop** |

| Metric | Initial Baseline (Cold + Dual Frame + Verbose Schema) | `v0.9.0` (Warm SSE + Single SoM + Temporal Engine) | Improvement |
|---|---:|---:|---|
| Model inference total | `~5,800 – 6,500 ms` | **`470 – 675 ms`** | **~10× faster** |
| End-to-end turn latency | `~6,800+ ms` | **`660 – 930 ms`** | **~8× faster** |
| Usable `#ID` on canvas/non-AX UI | `0 – 1` | **`20 – 65+`** | Zero-offset hits |
| Fast dynamic scene tracking | Unsupported | **30s CoW + Lucas-Kanade + Epistemic Gate** | Multi-round verified |

---

## Quick Start

### 1. Download Prebuilt Release

Grab the latest `.dmg` or `.zip` from [GitHub Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.0):

```bash
# CI builds are ad-hoc signed; clear the quarantine attribute before first launch
xattr -cr /Applications/SlimSkydive.app
open /Applications/SlimSkydive.app --args --debug
```

### 2. Build from Source

Requires **macOS 14.0+** (Apple Silicon recommended; macOS 26+ enables native `SpeechAnalyzer` / `SpeechDetector`) and **Swift 6.0+** (Xcode 16/26+ or Command Line Tools).

```bash
git clone https://github.com/Mosi-AI/SlimSkydive.git
cd SlimSkydive

# Run all 101 architecture & FROZEN-A..X contract checks (~31s cold in release)
swift run -c release SlimSkydiveChecks

# Build, icon-bundle, sign, and verify dist/SlimSkydive.app
./scripts/build-app.sh

# Run headless lifecycle + Vision/SoM self-test
./dist/SlimSkydive.app/Contents/MacOS/SlimSkydive --self-test
```

> **Tip for persistent TCC permissions during local development**: Create a self-signed code-signing certificate named `OpenSkydive Local Dev` in Keychain Access, then run `SIGN_IDENTITY="OpenSkydive Local Dev" ./scripts/build-app.sh` so macOS preserves Screen Recording and Accessibility grants across rebuilds.

### 3. Configure a Model Provider

Configure API keys in **Settings (`⌘,`)** (stored in macOS Keychain), or provide them via environment variables / `~/.env`. Secrets are never written to logs or debug traces.

| Provider | Suggested Model | Env Var (`~/.env`) | Default Endpoint / Notes |
|---|---|---|---|
| **DeepSeek (V4.1 Flash)** *(default)* | `deepseek-flash` | `DEEPSEEK_API_KEY` | `https://api.deepseek.com` (`thinking: disabled` SSE) |
| **Codex (persistent daemon)** | `gpt-6.1-terra` | None | Reuses local `codex app-server` session |
| **OpenAI (Responses WS)** | `gpt-6.1-terra` | `OPENAI_API_KEY` | `https://api.openai.com/v1` (persistent WebSocket) |
| **Anthropic Claude** | `claude-sonnet-4-5` | `ANTHROPIC_API_KEY` | `https://api.anthropic.com/v1` |
| **Google Gemini** | `gemini-2.5-flash` | `GEMINI_API_KEY` | `https://generativelanguage.googleapis.com/v1beta` |
| **OpenAI-Compatible** | `openai/gpt-4.1` | `OPENAI_COMPATIBLE_API_KEY` | OpenRouter, Qwen, vLLM, etc. |
| **Ollama (local)** | `qwen3-vl:8b` | None | `http://127.0.0.1:11434` (offline vision) |

### 4. Grant macOS Permissions

Open Settings (`⌘,`) and enable: **Screen Recording**, **Accessibility**, plus **Microphone** and **Speech Recognition** for live voice collaboration.

---

## Usage & Safety Controls

- **Collaboration Modes**: **Live Co-Pilot** (default — automates routine actions, hard-blocks password fields, pauses on payments/deletions/sends/risky commands), **Confirm Every Step** (highlights target and waits), and **Visual Guide Only** (draws boxes/arrows via `CanopyOverlay` without injecting input).
- **Dynamic Capsule**: Live voice mode collapses the panel into a `436×40pt` top pill; click the keyboard icon or press `⌃⌥ Space` to type at any time.

| Shortcut / Input | Action |
|---|---|
| `⌃⌥ Space` | Show/hide floating control bar, or toggle text input in Capsule mode |
| **Double-tap `Esc`** / `⌃⌥ .` | Highest-priority `0ms` emergency stop & clear overlays |
| Single `Esc` | Dismiss visual annotations or cancel a pending confirmation |
| Say *"stop" / "wait" / "cancel"* (`停 / 别动 / 取消`) | Local `0ms` stop (no cloud round-trip) |
| Say *"confirm" / "allow" / "yes"* (`确认 / 允许 / 继续`) | Approve a paused sensitive-action gate |
| **Move physical mouse `> 210pt`** | Instant manual takeover & abort current turn |
| `⌘D` (when focused) | Open live Trace & Latency Inspector (`~/.slimskydive/latest-debug-trace.md`, `0600`) |

---

## WebRTC Boundary & Roadmap

- **When NOT to wrap in WebRTC**: For HTTP/2 SSE image-text VLMs (`deepseek-flash`, Claude, Qwen-VL), `ScreenCaptureKit` frames and `AVAudioEngine` PCM already live in the same address space. Adding WebRTC encoding/jitter-buffer/transcoding only injects `50–120 ms` of unnecessary latency.
- **When WebRTC makes sense**: Only when connecting directly to end-to-end native audio-streaming models (e.g., OpenAI Realtime / GPT-Live) where Opus RTP/UDP + SCTP DataChannel bypass local ASR errors and TCP head-of-line blocking.

**Roadmap**
- [ ] **Optional Native WebRTC Realtime Provider** — Audio track + DataChannel tool calling reusing the existing Set-of-Mark & `WorldStateCache` execution layer.
- [ ] **Stabilize Experimental Full-Duplex** — Improve co-speech segmentation and speculative hit rate before promoting it to default.
- [ ] **Opt-In Semantic Bridges & Workflow Memory** — Plug browser/Electron semantic bridges (`.semanticBridge`) into `ClickChannel` alongside general preference memory.

---

## License

Released under the [MIT License](LICENSE).
