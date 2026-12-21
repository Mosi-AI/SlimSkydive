<div align="center">

<img src="docs/assets/logo.png" width="96" height="96" alt="SlimSkydive Logo" />

# SlimSkydive

**A fast, open-source macOS desktop co-pilot that works with the model of your choice.**

[![Platform](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square)](#quick-start)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square)](#architecture)
[![Demos](https://img.shields.io/badge/Live%20Demos-1080p%2060fps-24DBB8?style=flat-square)](https://mosi-ai.github.io/SlimSkydive/#demos)
[![Release](https://img.shields.io/badge/Release-v0.9.1-2563EB?style=flat-square)](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1)
[![License](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

**English** · [简体中文](README.zh-CN.md)

[Watch Demos](https://mosi-ai.github.io/SlimSkydive/#demos) · [Download](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1) · [Design](#how-its-designed) · [Architecture](#architecture) · [Technical Reference](ARCHITECTURE.md) · [Research](docs/RESEARCH.md)

</div>

---

SlimSkydive is a native macOS desktop co-pilot built in Swift 6. Start a session, speak normally or type a request, and it watches your primary display, understands what is on screen, and works beside you at sub-second speed — while stepping out of the way the instant you speak over it or grab the mouse.

OpenAI's Skydive showed what real-time desktop assistance feels like when a system stays continuously ready for the next signal, powered by a proprietary model, native audio tokens, and a closed WebRTC pipeline. SlimSkydive brings that same responsiveness to an open client. Perception, motion tracking, grounding, and safety run locally on your Mac, leaving the cloud model free to be swapped between DeepSeek, Codex, OpenAI, Claude, Gemini, or a local Ollama instance.

---

## Preview

Four unedited 1080p 60 fps recordings — continuous cup-tracking games (Levels 1 and 2), Chrome and arXiv PDF workflows, and live VS Code collaboration — are available on the **[project website](https://mosi-ai.github.io/SlimSkydive/#demos)**.

<div align="center">

**Dynamic Capsule** — collapses to a compact, click-through bar during active voice sessions

<img src="docs/assets/dynamic-capsule.png" width="436" alt="SlimSkydive Dynamic Capsule" />

<br/><br/>

**Control Bar** — steady voice by default, an opt-in full-duplex toggle, and execution modes

<img src="docs/assets/hud-panel.jpg" width="680" alt="SlimSkydive Control Bar" />

<br/><br/>

**Trace & Latency Inspector (`⌘D`)** — per-stage timing waterfall, annotated screen frame, and streamed model output

<img src="docs/assets/debug-panel.jpg" width="760" alt="SlimSkydive Trace and Latency Inspector" />

</div>

---

## How It Compares to Skydive

The comparison below draws only on OpenAI's published Skydive documentation, the GPT-6.1 Terra System Card appendix, and static client metadata reviewed in [docs/RESEARCH.md](docs/RESEARCH.md).

| | OpenAI Skydive | SlimSkydive |
|---|---|---|
| **Targeting** | Continuous compressed video stream backed by a proprietary grounding model. | Combines occlusion-aware Accessibility geometry, on-device OCR for sparse or canvas UIs, and zoomed crops before clicking small targets. |
| **Fast motion** | Observed server-side within video sampling limits and network latency. | Tracked continuously on-device so the model reasons once the scene settles — with a confidence gate that blocks blind guesses. |
| **Context & causality** | Stateful cloud transceiver managing long-session video history. | Compact multi-turn memory carrying only the most recent frame as an anchor, plus action receipts and structured before/after UI diffs. |
| **Stack & speed** | Custom inference stack, native audio tokens, and LiveKit WebRTC. | Standard HTTP/2 streaming with perception and connection warm-up overlapped with speech, reaching 660–930 ms end to end across pluggable models. |
| **Safety & control** | Two-tier cloud safeguards and physical input preemption. | Local password refusal, risky-action prompts, strict primary-display isolation, OS-level separation of real vs. synthetic input, and a full trace inspector. |

---

## How It's Designed

Most of the interesting work in a desktop assistant happens outside the model prompt. These are the decisions that shape SlimSkydive — and the tradeoffs behind them.

### Observe locally, reason occasionally

A desktop changes at 30 to 60 frames per second, while cloud vision models respond at roughly 0.5 to 1.5 Hz. Streaming every frame to the cloud costs bandwidth and latency and still misses brief visual transitions. SlimSkydive splits the loop in two: continuous frame observation, change detection, and motion tracking run entirely on the Mac, and the cloud model wakes up only when you speak or a moving scene settles. The deliberate tradeoff is scope — this architecture shines on everyday desktop workflows, turn-based tasks, and fast local tracking followed by a single decision, rather than 60 fps reflex action games.

### Refuse to guess when continuity breaks

Vision models rarely say "I lost track." When an animation blurs, frames drop, or an object disappears behind another, they still emit a plausible coordinate. SlimSkydive separates confidence in *what was observed* from planning *what to do next*. If continuity was not solidly maintained through a motion sequence, execution pauses and asks for a fresh look instead of clicking blindly. You give up a few speculative attempts in exchange for behavior you can trust.

### Ground targets structurally, then check visually

Raw pixel coordinates drift across Retina displays, overlapping windows, and small text; pure Accessibility trees disappear inside canvases, games, and custom-drawn shells. SlimSkydive merges both behind one target model: Accessibility elements are clipped against real WindowServer occlusion to find each control's largest clickable surface, sparse regions run on-device Neural Engine OCR in parallel, and tiny ambiguous targets are zoomed in before committing. Every subsequent frame also marks where the previous pointer action actually landed, giving the model simple visual feedback to correct misses on icon-only or canvas UIs.

### Keep memory compact and causal

Single-screenshot loops forget what they just tried and keep repeating failed clicks; appending every historical screenshot inflates latency and blurs which image is current. SlimSkydive maintains genuine multi-turn history while capping visual state to a single compact anchor from the preceding turn. Read-only inspection (zooming, observing) stays distinct from actions that change the screen. After each step, the model receives an action receipt alongside a structured before/after UI diff, making it clear whether an action worked and curbing useless loops.

### Parallelize the critical path — and wait on WebRTC

Real-time voice demos often reach for WebRTC by default. On an HTTP/2 image-text model where screen frames and microphone audio already live in the same process memory, inserting RTP encoding, jitter buffers, and server-side frame extraction only adds latency. SlimSkydive optimizes the path that actually matters today: warming up perception and network connections while you finish speaking, and streaming compact action plans that begin settling immediately. WebRTC belongs in the roadmap for end-to-end native audio/video models, where UDP and Opus can bypass local speech transcription and TCP head-of-line blocking altogether.

### Put the user ahead of every in-flight task

An asynchronous assistant will eventually try to act on an outdated screen unless old work can be invalidated cleanly. SlimSkydive stamps observations, plans, and actions with monotonic generation numbers so any mid-flight shift in the screen or your intent cancels stale execution before it touches the desktop. Physical mouse and keyboard events are tagged separately from synthetic ones at the OS level, so the assistant never interrupts itself — while your stop words, double-`Esc`, or a sharp move of the mouse take over locally with zero network round-trip. Sometimes that throws away a nearly finished turn; that is the right side to err on.

### Ground local voice in what's on screen

On-device speech recognition keeps audio private and fast, though it can stumble on domain jargon and homophones. SlimSkydive feeds visible labels from the active screen and phonetic alternatives into intent resolution, letting screen context clear up ambiguous words. It also defaults to steady turn-taking rather than firing speculative cloud requests mid-sentence, keeping full-duplex listening as an opt-in experiment. Short, isolated cross-language commands still trail native audio-token models — a gap noted openly in the roadmap. Beneath all of this, core rules for geometry, occlusion, tracking, safety, and state live in a UI-free Swift module guarded by deterministic headless checks, so the system stays easy to reason about as it grows.

---

## Architecture

### High-Level Overview

```mermaid
flowchart LR
    User["User (Voice / Mouse / Stop)"]
    Screen["Primary Display"]
    S1["On-Device Perception & Tracking"]
    S2["Multi-Turn Planner (Any VLM)"]
    Gate["Safety, Confidence & Generation Gates"]
    Act["Native Input & Visual Feedback"]

    User -->|"Intent"| S2
    User -->|"0 ms stop / takeover"| Gate
    Screen -->|"Frames + semantic tree"| S1
    S1 -->|"Targets / settled events"| S2
    S2 -->|"Action plan"| Gate
    Gate -->|"Approved"| Act
    Act -->|"Pointer / keys / scroll"| Screen
    Act -->|"Status / overlay"| User
```

### Control Loop

```mermaid
flowchart TB
    subgraph Input["1. Input & Isolation"]
        Mic["Microphone"] --> Voice["Streaming ASR & Screen Grounding"]
        Display["Mac Primary Display"] --> Capture["Screen Stream & Change Gate"]
        Phys["Physical Input / Emergency Stop"] --> Arbiter["Physical vs. Synthetic Arbiter"]
    end

    subgraph S1["2. Perception & Motion (On-Device)"]
        AX["Accessibility & Z-Order Occlusion"]
        OCR["On-Device OCR / Layout"]
        Targets["Versioned Target Store"]
        Overlay["Annotated Frame & Last-Click Marker"]
        Motion["Motion & Continuity Tracker"]
    end

    subgraph S2["3. Planning & Memory (Cloud or Local VLM)"]
        Session["Multi-Turn Session, UI Diffs & Loop Guard"]
        Router["Streaming Model Router"]
    end

    subgraph Exec["4. Gates & Execution"]
        Policy["Local Safety Policy"]
        Epistemic["Confidence Gate"]
        Fence["Generation Execution Gate"]
        Actuator["IME-Immune Native Input"]
        HUD["Capsule HUD & Click-Through Overlay"]
    end

    Display --> AX
    Capture --> OCR
    Capture --> Motion
    AX --> Targets
    OCR --> Targets
    Targets --> Overlay
    Overlay -->|"Frame + targets"| Session
    Motion -->|"Settled state"| Session
    Voice -->|"Transcript + alternatives"| Session
    Session <-->|"Compact context / streamed plan"| Router
    Session --> Policy
    Session --> Epistemic
    Motion --> Epistemic
    Policy --> Fence
    Epistemic --> Fence
    Voice -->|"Local stop / interrupt"| Fence
    Arbiter -->|"Instant takeover"| Fence
    Fence --> Actuator
    Fence --> HUD
    Actuator -->|"Drive primary display"| Display
```

Implementation constants, coordinate schemas, and module-by-module details live in [ARCHITECTURE.md](ARCHITECTURE.md).

---

## Performance

Measured on **Apple Silicon** with the default **DeepSeek V4.1 Flash** SSE endpoint (`thinking: disabled`):

| Stage | Typical Latency | Notes |
|---|---:|---|
| Speech endpoint → final transcript | `24 – 67 ms` | Streamed while speaking |
| Perception (Accessibility + OCR) | **`0 ms` extra wait** | Prewarmed during speech |
| Model TTFT + streamed action plan | `470 – 675 ms` | Prewarmed connection, compact early-stop output |
| Local safety gate + desktop actuation | `69 – 260 ms` | Click, hotkey, scroll, or IME-immune text input |
| **End to end (speech end → action done)** | **`660 – 930 ms`** | Sub-second interactive loop |

On canvas and custom-drawn interfaces with little or no Accessibility metadata, hybrid perception typically surfaces **20–65+ clickable targets** directly.

---

## Quick Start

### Download

Grab the latest `.dmg` or `.zip` from [GitHub Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1):

```bash
# CI builds are ad-hoc signed; clear quarantine before first launch
xattr -cr /Applications/SlimSkydive.app
open /Applications/SlimSkydive.app --args --debug
```

### Build from Source

Requires **macOS 14.0+** (Apple Silicon recommended; macOS 26+ enables native `SpeechAnalyzer`) and **Swift 6.0+**.

```bash
git clone https://github.com/Mosi-AI/SlimSkydive.git
cd SlimSkydive

# Run 101 headless architecture & invariant checks
swift run -c release SlimSkydiveChecks

# Build, sign, and verify dist/SlimSkydive.app
./scripts/build-app.sh

# Run end-to-end lifecycle + perception self-test
./dist/SlimSkydive.app/Contents/MacOS/SlimSkydive --self-test
```

To keep Screen Recording and Accessibility permissions across local rebuilds, sign with a self-signed certificate: `SIGN_IDENTITY="<cert name>" ./scripts/build-app.sh`.

### Choose a Model

Store API keys in **Settings (`⌘,`)** (macOS Keychain) or via environment variables / `~/.env`. Secrets are never written to logs or traces.

| Provider | Model | Auth | Notes |
|---|---|---|---|
| **DeepSeek** *(default)* | `deepseek-flash` | `DEEPSEEK_API_KEY` | Low-latency SSE (`thinking: disabled`) |
| **Codex** | `gpt-6.1-terra` | Local daemon | Reuses persistent `codex app-server` |
| **OpenAI** | `gpt-6.1-terra` | `OPENAI_API_KEY` | Persistent Responses WebSocket |
| **Anthropic Claude** | `claude-sonnet-4-5` | `ANTHROPIC_API_KEY` | Standard Messages API |
| **Google Gemini** | `gemini-2.5-flash` | `GEMINI_API_KEY` | Standard Gemini API |
| **OpenAI-Compatible** | `openai/gpt-4.1` | `OPENAI_COMPATIBLE_API_KEY` | OpenRouter, Qwen, vLLM, etc. |
| **Ollama (local)** | `qwen3-vl:8b` | None | Offline local vision |

### Permissions & Controls

Grant **Screen Recording** and **Accessibility** in Settings (`⌘,`), plus **Microphone** and **Speech Recognition** for voice sessions.

- **Modes**: **Live Co-Pilot** (routine actions run freely; passwords are refused; payments, deletions, sends, and risky commands pause for confirmation), **Confirm Every Step**, and **Visual Guide Only** (on-screen annotations without input injection).
- **Shortcuts**: `⌃⌥ Space` toggles the HUD; double-tap `Esc` / `⌃⌥ .` or say *"stop / wait / cancel"* halts immediately; moving the mouse sharply hands control back; `⌘D` opens the trace inspector.

---

## Repository Layout

```text
SlimSkydive/
├── Sources/SlimSkydiveCore/     # UI-free domain core (geometry, grounding, tracking, safety, state)
├── Sources/SlimSkydive/         # macOS runtime (capture, perception, voice, router, actuation, HUD)
├── Sources/SlimSkydiveChecks/   # 101 deterministic headless checks
├── docs/RESEARCH.md             # Primary-source study of Skydive and open-source peers
├── site/                        # Bilingual project site & unedited demo videos
└── ARCHITECTURE.md              # Detailed technical reference
```

---

## Roadmap

- **Native WebRTC Realtime provider** — Connect directly to end-to-end audio/video models via RTP and DataChannel while reusing local grounding and actuation.
- **Pluggable local policies** — Extend on-device continuous observation toward low-latency reflex control loops.
- **Stronger short-utterance Mandarin ASR** — Evaluate short-form dictation and optional local or cloud speech backends alongside Apple Speech.
- **Opt-in semantic bridges** — Integrate browser and Electron bridges into the shared targeting model.

---

## License

Released under the [MIT License](LICENSE).
