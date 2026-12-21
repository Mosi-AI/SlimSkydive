<div align="center">

<img src="docs/assets/logo.png" width="96" height="96" alt="SlimSkydive Logo" />

# SlimSkydive

**Open, native, sub-second desktop co-piloting for macOS — without locking you into a closed model or video stack.**

Swift 6 Strict Concurrency · System 1 / System 2 Split · Model-Agnostic · Local Deterministic Safety

[![Platform](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square)](#quick-start)
[![Swift](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?style=flat-square)](#architecture)
[![Website](https://img.shields.io/badge/Live%20Site-Demos%20%26%20Overview-24DBB8?style=flat-square)](https://mosi-ai.github.io/SlimSkydive/)
[![Release](https://img.shields.io/badge/Release-v0.9.1-2563EB?style=flat-square)](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1)
[![Latency](https://img.shields.io/badge/E2E%20Latency-660--930ms-10B981?style=flat-square)](#performance)
[![Checks](https://img.shields.io/badge/SlimSkydiveChecks-101%20Passed-059669?style=flat-square)](#2-build-from-source)
[![License](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

**English** · [简体中文](README.zh-CN.md)

[Live Site & Video Demos](https://mosi-ai.github.io/SlimSkydive/#demos) · [Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1) · [Skydive vs. SlimSkydive](#skydive-vs-slimskydive) · [Architecture](ARCHITECTURE.md) · [Research Notes](docs/RESEARCH.md)

</div>

---

OpenAI **Skydive** showed that real-time desktop co-piloting works — by always staying ready for the next signal. It achieved that speed by rebuilding the inference stack around a proprietary model (`GPT-6.1 Terra`), native audio tokens, and a closed WebRTC video pipeline.

**SlimSkydive takes the complementary path.** Rather than patching around slow screenshot polling or trying to clone a closed cloud stack, it moves **grounding, 30 fps temporal perception, causal memory, and deterministic safety** into a pure native Swift 6 client. The result is an open, auditable, sub-second co-pilot that works with DeepSeek, Codex, OpenAI, Claude, Gemini, or local Ollama models.

> **Scope & Honesty**: Every statement about OpenAI Skydive below cites publicly released documentation, the GPT-6.1 Terra System Card appendix, and static client clues compiled in [docs/RESEARCH.md](docs/RESEARCH.md) — no speculation about closed server internals. Cloud VLMs run at ~0.5–1.5 Hz and are well-suited to desktop workflows, discrete/turn-based tasks, and *local 30 fps watch → single decision* problems; they are **not** designed for 60 fps reflex/action games without a dedicated on-device control policy.

---

## Skydive vs. SlimSkydive

| Axis | OpenAI Skydive *(public docs / static clues)* | Structural Constraint | How SlimSkydive Improves or Complements It |
|---|---|---|---|
| **Grounding**<br/>*Hitting the right target* | Continuous H.264 desktop video stream plus keyframe fallback, backed by proprietary visual grounding (`GPT-6.1 Terra`). | General VLMs viewing compressed video frames miss small text, unlabelled icons, and occluded controls. | **Hybrid 3-Channel Grounding**: `AXUIElement` with Z-order occlusion culling and 2D CSG largest-free-surface `#ID` handles → parallel Apple Neural Engine OCR on canvas/sparse-AX apps → high-res ROI `zoom` before clicking tiny targets. |
| **Time & Motion**<br/>*Handling fast visual change* | Cloud-side video ingestion observes animations and transitions within round-trip RTT and sampling limits. | Millisecond swaps and transient reveals slip past low-rate sampling, and ungrounded VLMs tend to guess. | **System 1 / System 2 Split**: On-device 30 fps `ScreenCaptureKit` ring buffer (`30s` CoW) runs Lucas-Kanade optical flow and bidirectional verification locally, waking the cloud VLM once at settle time. **`TemporalEpistemicGate`** hard-blocks blind clicks when confidence isn't earned. |
| **Memory & Causality**<br/>*Knowing what actually happened* | Stateful cloud transceiver maintains long-session video context and compaction behind a closed service. | Stateless third-party APIs either lose continuity or bloat TTFT with stacked screenshots, with no proof an action took effect. | **Model-Agnostic Causal Memory**: Genuine multi-turn `messages[]` (retaining a compact `672×378` visual anchor only on turn `N−1`) paired with immutable action receipts and structured `UIElementDelta` before/after diffs. |
| **Latency & Openness**<br/>*Not locked to one vendor* | Custom serving stack, native audio tokens, and LiveKit WebRTC (`WARP`-style handshake optimizations) yield 17×–26× gains over legacy CUA. | Tied to one closed model, subscription, and macOS 26+ pipeline; switching models collapses back to 5–15 s/step turn-based polling. | **Client-Side Critical-Path Parallelism**: Prewarms AX, ANE Vision, and TLS during speech (`0 ms` extra perception wait after endpointing), streams compact null-free plans with early-stop, and uses IME-immune native input — **`660–930 ms` end-to-end** across open & commercial models. |
| **Safety & Auditability**<br/>*Trusting execution* | Cloud two-tier real-time safeguards, mandatory confirmations, and physical input preemption (closed policy). | Opaque moderation cannot be audited locally; multi-monitor bleed and self-triggered interrupts are hard to diagnose. | **Local Deterministic Guardrails & White-Box Trace**: Hard password refusal and risky-action prompts enforced locally; strict `CGMainDisplayID` primary-display isolation; magic-tagged physical input arbitration (`0 ms` double-`Esc` kill switch); built-in `⌘D` waterfall trace and **101 headless regression checks**. |

---

## Preview

> **Watch all 4 unedited 1080p 60 fps recordings** (Shell Game Lv 1 & Lv 2, Chrome & arXiv PDF, VS Code) on the **[Live Project Site](https://mosi-ai.github.io/SlimSkydive/#demos)**.

<div align="center">

**Dynamic Capsule** — collapses to a `436×40pt` click-through pill during live voice sessions

<img src="docs/assets/dynamic-capsule.png" width="436" alt="SlimSkydive Dynamic Capsule" />

<br/><br/>

**Floating Control Bar** — steady non-full-duplex default, opt-in experimental duplex toggle, and mode selector

<img src="docs/assets/hud-panel.jpg" width="680" alt="SlimSkydive Floating Control Bar" />

<br/><br/>

**Real-Time Trace & Latency Inspector (`⌘D`)** — per-stage waterfall, live SoM frame preview, and raw SSE output

<img src="docs/assets/debug-panel.jpg" width="760" alt="SlimSkydive Trace and Latency Inspector" />

</div>

---

## Five Architectural Decisions

Instead of accumulating per-app fixes, SlimSkydive is organized around five orthogonal invariants (full implementation details live in [ARCHITECTURE.md](ARCHITECTURE.md)):

1. **System 1 Local Observation / System 2 Cloud Reasoning** — Continuous motion is measured on-device at 30 fps (`PrimaryScreenStream` + `TemporalObserver` + `TemporalEpistemicGate`); the cloud VLM only reasons when a causal event settles or the user speaks.
2. **Unified Hybrid Perception in `0..1000` Space** — Native Accessibility, WindowServer Z-order, ANE Vision OCR, and zoomed ROI crops share one normalized coordinate frame and ViT-aligned upload geometry (`1064×588` = `38×21` patches of `28×28`, ~33% fewer visual tokens with no padding).
3. **Causal Turn Memory Without Screenshot Bloat** — Every turn passes real `messages[]` context (one `N−1` thumbnail, older images stripped), read/write tool separation, and structured `UIElementDelta` outcomes — replacing stateless prompt patches.
4. **Zero-Wait Critical Path Over Standard Protocols** — Perception and TLS warm up during speech; compact streaming payloads terminate at brace closure. We deliberately avoid wrapping HTTP/2 VLMs in WebRTC where transcoding and jitter buffers would only add `50–120 ms` of latency.
5. **Deterministic Control & Frozen-Core Verification** — `SafetyPolicy`, `CGMainDisplayID` clamping, and synthetic-event magic-number filtering keep the user unconditionally in command. Pure domain logic (`SlimSkydiveCore`) carries zero AppKit dependency and is locked by **101 append-only regression checks (`FROZEN-A ~ FROZEN-X`)**.

---

## Architecture

### High-Level Overview

```mermaid
flowchart LR
    User["User (Voice / Mouse / Double Esc)"]
    Screen["Mac Primary Display (CGMainDisplayID)"]
    Perceive["System 1: Hybrid Perception & 30 fps Flow"]
    Agent["System 2: Causal Memory & Any VLM"]
    Safety["Deterministic Safety & Epistemic Gate"]
    Act["Native Execution & HUD"]

    User -->|"Voice intent"| Agent
    User -->|"0ms stop / interrupt / takeover"| Safety
    Screen -->|"30 fps frames + AX tree"| Perceive
    Perceive -->|"SoM frame / #IDs / settled tracks"| Agent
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

    subgraph Perception["2. Hybrid Perception & Temporal Engine (System 1)"]
        AX["AXInspector (Z-Order Culling / 2D CSG)"]
        Vision["VisionPerception (ANE ROI / .sparseInterior OCR)"]
        Cache["WorldStateCache + ClickChannel (Versioned #ID Handles)"]
        SoM["SoMAnnotator (1064x588 / #ID / Rulers / Reticle)"]
        Temporal["TemporalObserver (2x2 Lucas-Kanade Flow / Dual-Scale Tracker)"]
    end

    subgraph Brain["3. Orchestration, Memory & Inference (System 2)"]
        Session["SessionController (messages[] / UIElementDelta / AUTO_REARM)"]
        SM["TurnStateMachine (Dead Actions / LOOP_GUARD / Cycle Reset)"]
        Router["ModelRouter (DeepSeek SSE / Codex / OpenAI WS / Claude / Gemini / Ollama)"]
    end

    subgraph Exec["4. Safety Gates & Native Execution"]
        Policy["SafetyPolicy (Auto / Password Refuse / Risk Prompt)"]
        Epistemic["TemporalEpistemicGate (Blind-Click Blocker)"]
        Gate["ActionGate (Atomic Execution & Preemption)"]
        Actuator["DesktopActuator (CGEvent / IME-Immune Input / Phased Scroll)"]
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
    Temporal -->|"Causal watermark / settled tracks"| Session
    Voice -->|"ASR text / hotword grounding"| Session
    Session <--> SM
    Session <-->|"1064x588 frame + N-1 thumb / SSE"| Router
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

### Repository Layout

```text
SlimSkydive/
├── .github/workflows/             # macOS arm64 release CI & GitHub Pages deployment
├── Package.swift                  # Swift 6.0 (SlimSkydiveCore / SlimSkydive / SlimSkydiveChecks)
├── ARCHITECTURE.md                # Deep-dive system & real-time control loop documentation
├── Resources/Info.plist           # Bundle metadata & macOS TCC usage descriptions
├── Sources/
│   ├── SlimSkydiveCore/           # AppKit-free domain core (Geometry, 2D CSG, ClickChannel, TemporalObservation, Safety, State Machine)
│   ├── SlimSkydive/               # Native macOS runtime (ScreenCaptureKit, AX/Vision, Voice, ModelRouter, Actuator, HUD, Debug)
│   └── SlimSkydiveChecks/         # 101 headless deterministic checks (FROZEN-A ~ FROZEN-X)
├── docs/
│   ├── RESEARCH.md                # Primary-source study of OpenAI Skydive & open-source peers
│   └── assets/                    # App icon and interface preview captures
├── site/                          # Minimal bilingual project site + 1080p 60 fps demo media
└── scripts/                       # build-app.sh (build/sign/pack) & icon.swift
```

---

## Performance

Measured on **Apple Silicon Mac** (`1920×1080` primary display, local `1344×756`, cloud upload `1064×588`, **DeepSeek V4.1 Flash SSE**, `thinking: disabled`):

| Stage | Measured Range | Notes |
|---|---:|---|
| Voice endpoint → final ASR settle | `24 – 67 ms` | Streamed live while speaking |
| Snapshot + SoM / ruler / reticle encode | `5 – 15 ms` | CoreGraphics + CoreText + JPEG |
| AX + ANE Vision (prewarmed during speech) | **`0 ms` extra wait** | `~150–270 ms` on un-prewarmed continuations |
| Model TTFT | `220 – 573 ms` | Fast structured continuations (`~272–515 ms` warm typical) |
| Streamed JSON generation | `95 – 175 ms` | Compact null-free contract + brace-balance early-stop |
| Model total | **`470 – 675 ms`** | TTFT + stream generation |
| Safety gate + desktop execution | `69 – 260 ms` | Hotkey `~69ms`, click `~105–150ms`, scroll/type `~140–260ms` |
| **End-to-end (speech end → action done)** | **`660 – 930 ms`** | **Sub-second real-time loop** |

| Metric | Initial Baseline *(cold + dual frame + verbose schema)* | Current (`v0.9.x` architecture) | Gain |
|---|---:|---:|---|
| Model inference total | `~5,800 – 6,500 ms` | **`470 – 675 ms`** | **~10× faster** |
| End-to-end turn latency | `~6,800+ ms` | **`660 – 930 ms`** | **~8× faster** |
| Usable `#ID` on canvas / non-AX UI | `0 – 1` | **`20 – 65+`** | Zero-offset hits |
| Fast dynamic motion tracking | Unsupported | **30 fps CoW + Lucas-Kanade + Epistemic Gate** | Multi-round verified |

---

## Quick Start

### 1. Download Prebuilt Release

Download the latest `.dmg` or `.zip` from [GitHub Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1):

```bash
# CI builds are ad-hoc signed; clear the quarantine attribute before first launch
xattr -cr /Applications/SlimSkydive.app
open /Applications/SlimSkydive.app --args --debug
```

### 2. Build from Source

Requires **macOS 14.0+** (Apple Silicon recommended; macOS 26+ enables native `SpeechAnalyzer` / `SpeechDetector`) and **Swift 6.0+**.

```bash
git clone https://github.com/Mosi-AI/SlimSkydive.git
cd SlimSkydive

# Run all 101 architecture & FROZEN-A..X regression checks (~31s cold in release)
swift run -c release SlimSkydiveChecks

# Build, icon-bundle, sign, and verify dist/SlimSkydive.app
./scripts/build-app.sh

# Run headless lifecycle + Vision/SoM self-test
./dist/SlimSkydive.app/Contents/MacOS/SlimSkydive --self-test
```

> **Persistent TCC Permissions**: Create a self-signed code-signing certificate (e.g. `OpenSkydive Local Dev`) in Keychain Access and pass `SIGN_IDENTITY="OpenSkydive Local Dev" ./scripts/build-app.sh` so macOS preserves Screen Recording and Accessibility grants across rebuilds.

### 3. Configure a Model Provider

Save API keys in **Settings (`⌘,`)** (macOS Keychain), or provide them via environment variables / `~/.env`. Secrets are never written to logs or traces.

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

Enable **Screen Recording** and **Accessibility** in Settings (`⌘,`), plus **Microphone** and **Speech Recognition** for live voice sessions.

---

## Controls & Safety

- **Modes**: **Live Co-Pilot** (default — routine actions flow, passwords hard-refused, payments/deletions/sends/risky commands paused for confirmation), **Confirm Every Step** (target previewed before execution), and **Visual Guide Only** (draws annotations without injecting input).
- **Default Steady Voice**: Non-full-duplex mode is enabled by default to eliminate wasted speculative calls; experimental full-duplex can be toggled explicitly in Settings.

| Shortcut / Input | Action |
|---|---|
| `⌃⌥ Space` | Toggle floating control bar, or open text input in Capsule mode |
| **Double-tap `Esc`** / `⌃⌥ .` | Highest-priority `0 ms` emergency stop & clear overlays |
| Single `Esc` | Dismiss visual annotations or cancel a pending confirmation |
| Say *"stop" / "wait" / "cancel"* (`停 / 别动 / 取消`) | Local `0 ms` stop (no cloud round-trip) |
| Say *"confirm" / "allow" / "yes"* (`确认 / 允许 / 继续`) | Approve a paused sensitive-action guardrail |
| **Move physical mouse `> 210pt`** | Instant manual takeover & abort current turn |
| `⌘D` (when focused) | Open Trace & Latency Inspector (`~/.slimskydive/latest-debug-trace.md`, `0600`) |

---

## WebRTC Boundary & Roadmap

- **Why not wrap HTTP/2 VLMs in WebRTC?** Screen frames and mic PCM already live in the same macOS process memory; adding RTP encoding, jitter buffers, and transcoding in front of SSE image-text APIs only introduces `50–120 ms` of avoidable latency.
- **When WebRTC belongs**: Strictly when connecting directly to end-to-end native audio-video models (e.g., OpenAI Realtime / GPT-Live), where Opus RTP/UDP and SCTP DataChannel bypass local ASR errors and TCP head-of-line blocking.

**Roadmap**
- [ ] **Optional Native WebRTC Realtime Provider** — Direct audio track + DataChannel tool calling reusing `WorldStateCache` and Set-of-Mark.
- [ ] **Local System 1 Reflex Policies** — Extend the on-device 30 fps observer pattern beyond tracking to pluggable low-latency control loops.
- [ ] **Higher-Accuracy Mandarin Short-Utterance ASR** — Evaluate `DictationTranscriber(.shortForm)` and optional local/cloud Chinese ASR backends alongside offline Apple Speech.
- [ ] **Opt-In Semantic Bridges** — Plug browser/Electron bridges (`.semanticBridge`) cleanly into the unified targeting abstraction.

---

## License

Released under the [MIT License](LICENSE).
