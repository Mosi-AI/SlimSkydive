<div align="center">

<img src="docs/assets/logo.png" width="96" height="96" alt="SlimSkydive Logo" />

# SlimSkydive

**A fast, open-source desktop co-pilot that works with the model of your choice.**

[![Platform](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square)](#quick-start)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square)](#architecture)
[![Checks](https://img.shields.io/badge/Headless%20Checks-124%20passing-10B981?style=flat-square)](#quick-start)
[![Demos](https://img.shields.io/badge/Live%20Demos-1080p-24DBB8?style=flat-square)](https://mosi-ai.github.io/SlimSkydive/#demos)
[![Release](https://img.shields.io/badge/Release-v0.9.1-2563EB?style=flat-square)](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1)
[![License](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

**English** · [简体中文](README.zh-CN.md)

[Watch Demos](https://mosi-ai.github.io/SlimSkydive/#demos) · [Download](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1) · [Design](#how-its-designed) · [Architecture](#architecture) · [Technical Reference](ARCHITECTURE.md) · [Research](docs/RESEARCH.md)

</div>

---

SlimSkydive is a native desktop co-pilot built in Swift 6. Start a session, speak normally (in English or Chinese) or type a request, and it watches your primary display, understands what is on screen, and works beside you at sub-second speed — while stepping out of the way the instant you speak over it or grab the mouse.

OpenAI's Skydive showed what real-time desktop assistance feels like when a system stays continuously ready for the next signal, powered by a proprietary model, native audio tokens, and a closed WebRTC pipeline. SlimSkydive brings that same responsiveness to an open client. Perception, motion tracking, grounding, and safety run locally on your Mac, supporting both native streaming tool calling (GUI + bounded local workspace tools) and a strict `--gui-only` pure-visual mode, while leaving the model free to swap between DeepSeek, Codex, OpenAI, Claude, Gemini, or a local Ollama instance.

---

## Preview

Six unedited 1080p recordings with audio are live on the **[project website](https://mosi-ai.github.io/SlimSkydive/#demos)**:

| Demo | What It Demonstrates | Duration |
|---|---|---:|
| **Samsung IR → WPS Financial Deck** | One-take natural voice cross-app workflow: Chrome Incognito research on Samsung Electronics IR (2020–2026) → local 4-slide WPS PPT with centered cover, 4×8 aligned table, native clustered column chart, and executive takeaways. | `4:59` |
| **Shell Game (English Voice · Lv 1 → Lv 2)** | Pure-English voice & English Dynamic Island UI: 4/4 flawless Level 1 clear, automatic Level Complete modal detection into Level 2, and instant voice stop. | `1:10` |
| **OSWorld2 · ExpenseFlow Audit** | Multi-tab cross-verification across Reimbursement Tutorial, MailHub, and ChaseBank statements → 3-line claim submission with matching PDF receipts (`8/8 PASS`). | `1:06` |
| **OSWorld2 · SRE P1 Incident Triage** | Incident Runbook + CloudOps Alerts + TeamChat correlation → overrides stale hypothesis with verified root cause, rollback target, and `kubectl` mitigation (`7/7 PASS`). | `0:58` |
| **Chrome & arXiv Paper Reading** | Voice-driven search, screen-context ASR disambiguation, multi-turn scrolling, and reading *Attention Is All You Need*. | `4:11` |
| **VS Code Live Coding** | Hybrid AX + on-device visual grounding inside the editor with click-through visual cues and IME-immune text input. | `1:27` |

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
| **Targeting** | Continuous compressed video stream backed by a proprietary grounding model. | Occlusion-aware Accessibility geometry, on-device OCR, and zoomed crops unified under one target model across native apps, custom suites, and web canvases. |
| **Fast motion** | Observed server-side within video sampling limits and network latency. | Tracked locally at 30 fps so the model reasons once motion settles — with a confidence gate that blocks blind guesses. |
| **Context & causality** | Stateful cloud transceiver managing long-session video history. | Two-tier memory: lightweight working turns (single N−1 visual anchor, receipts, UI diffs) plus persistent session facts for multi-app workflows. |
| **Execution & speed** | Custom inference stack, native audio tokens, and LiveKit WebRTC. | Native streaming tool calling over standard HTTP/2 (hybrid or pure-GUI), reaching 660–930 ms end to end across pluggable models. |
| **Safety & control** | Two-tier cloud safeguards and physical input preemption. | Primary-display isolation, local credential refusal, risky-action prompts, 0 ms physical takeover, and a full trace inspector. |

---

## How It's Designed

Most of the real engineering in a desktop co-pilot lives outside the model prompt. Six architectural principles define SlimSkydive:

### 1. Observe locally, reason on demand

A desktop updates at 30 to 60 fps while cloud vision models respond at roughly 0.5 to 1.5 Hz. Streaming every frame to the cloud adds latency and still misses brief transitions. SlimSkydive splits the loop in two: screen capture, change detection, and motion tracking run continuously on-device, waking the cloud model only when you speak, a moving scene settles, or the screen changes state. It is built for real desktop work, multi-step workflows, and tracked visual decisions rather than 60 fps reflex action games.

### 2. Ground structurally, verify visually

Raw pixel coordinates drift across displays and small text; pure Accessibility trees disappear inside canvases, games, and custom-drawn apps. SlimSkydive merges both behind one numbered target model (`#ID`): Accessibility elements are clipped against real WindowServer occlusion to find each control's largest clickable surface, on-device OCR and visual targeting seamlessly cover sparse or custom-drawn UIs, and tiny targets zoom in before clicking. Every subsequent frame also marks where the last pointer action landed (`⊕`), letting the model self-correct visually.

### 3. Unify GUI and local tools in one loop

Instead of bolting brittle JSON scripts onto a chat loop, desktop actions and bounded local workspace tools (`read_file`, `write_file`, `edit_file`, `run_command`) share a single typed schema, one streaming tool-calling runtime, and one safety policy. When you want strict visual-only automation, a single flag (`--gui-only`) restricts the assistant purely to GUI interaction.

### 4. Separate working turns from session memory

Long cross-app tasks break down in two opposite ways: piling up screenshots slows every turn, while evicting early results causes amnesia mid-workflow. SlimSkydive separates memory into two tiers: **working turns** carry only the preceding frame as a compact anchor alongside tool receipts and before/after UI diffs, while **session memory** preserves verified conclusions from completed subtasks across apps. A built-in cycle guard detects repetitive loops and breaks out early.

### 5. Refuse to guess when continuity breaks

Vision models rarely say *"I lost track."* When an animation blurs, frames drop, or objects cross paths, they still emit a plausible coordinate. SlimSkydive decouples confidence in *what was observed* from planning *what to click next* — pausing to re-observe whenever local tracking continuity is uncertain.

### 6. Keep the human ahead of every action

Monotonic generation fences invalidate stale plans the instant the screen or your intent shifts. Physical input is tagged separately from synthetic events at the OS level, so voice stops, double-`Esc`, or a sharp move of the mouse take over locally with zero network round-trip. Strict primary-display isolation (moving off-screen target windows onto the main display without disturbing secondary full-screen spaces), bilingual screen-grounded voice, local credential refusal, and risky-action confirmation all build on a UI-free Swift 6 core verified by **124 deterministic headless checks**.

---

## Architecture

### High-Level Overview

```mermaid
flowchart LR
    User["User (Bilingual Voice / Mouse / Stop)"]
    Screen["Primary Display"]
    S1["On-Device Perception & 30 fps Tracking"]
    S2["Two-Tier Memory & Tool-Calling Planner"]
    Gate["Safety, Confidence, Cycle & Generation Gates"]
    Act["GUI + Local Tools & Ambient Capsule HUD"]

    User -->|"Intent"| S2
    User -->|"0 ms stop / takeover"| Gate
    Screen -->|"Frames + semantic tree"| S1
    S1 -->|"Unified #ID targets / settled state"| S2
    S2 -->|"Streaming tool calls"| Gate
    Gate -->|"Approved"| Act
    Act -->|"Pointer / keys / workspace tools"| Screen
    Act -->|"Bilingual status / overlay"| User
```

### Control Loop

```mermaid
flowchart TB
    subgraph Input["1. Input & Primary-Display Isolation"]
        Mic["Microphone"] --> Voice["Bilingual Streaming ASR & Screen Grounding"]
        Display["Mac Primary Display"] --> Capture["Screen Stream & Primary Workspace Guard"]
        Phys["Physical Input / Emergency Stop"] --> Arbiter["Physical vs. Synthetic Arbiter"]
    end

    subgraph S1["2. Unified Perception & Motion (On-Device)"]
        AX["Accessibility & Z-Order Occlusion"]
        OCR["On-Device OCR & Visual Target Recovery"]
        Targets["Versioned #ID Target Store"]
        Overlay["Annotated Frame & Last-Click Marker (⊕)"]
        Motion["30 fps Motion & Continuity Tracker"]
    end

    subgraph S2["3. Memory & Tool-Calling Planner (Cloud or Local VLM)"]
        Session["Two-Tier Memory (Session Facts + N−1 Turns + UI Diffs)"]
        Router["Streaming Tool-Calling Router (Hybrid / --gui-only)"]
    end

    subgraph Exec["4. Deterministic Gates & Execution"]
        Policy["Local Safety Policy & Cycle Guard"]
        Epistemic["Confidence Gate"]
        Fence["Generation Execution Fence"]
        Actuator["IME-Immune GUI + Bounded Local Tools"]
        HUD["Bilingual Dynamic Capsule & ⌘D Trace"]
    end

    Display --> AX
    Capture --> OCR
    Capture --> Motion
    AX --> Targets
    OCR --> Targets
    Targets --> Overlay
    Overlay -->|"Frame + #ID targets"| Session
    Motion -->|"Settled state"| Session
    Voice -->|"Transcript + screen context"| Session
    Session <-->|"Two-tier context / streaming tool calls"| Router
    Session --> Policy
    Session --> Epistemic
    Motion --> Epistemic
    Policy --> Fence
    Epistemic --> Fence
    Voice -->|"0 ms local stop"| Fence
    Arbiter -->|"0 ms takeover"| Fence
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
| Model TTFT + streamed tool call | `470 – 675 ms` | Prewarmed connection, compact output |
| Local gates + desktop actuation | `69 – 260 ms` | Click, hotkey, scroll, or IME-immune text input |
| **End to end (speech end → action done)** | **`660 – 930 ms`** | Sub-second interactive loop |

**Why HTTP/2 streaming before WebRTC?** When screen frames and microphone audio already share local process memory and models speak HTTP/2 image-text streaming, wrapping them in RTP encoding and jitter buffers only adds latency. SlimSkydive overlaps perception and connection warm-up with speech today, reserving WebRTC for end-to-end native audio/video models. On canvas and custom-drawn interfaces with little Accessibility metadata, unified perception typically surfaces **20–65+ clickable targets** directly.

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

# Run 124 headless architecture & invariant checks
swift run -c release SlimSkydiveChecks

# Build, sign, and verify dist/SlimSkydive.app
./scripts/build-app.sh

# Run end-to-end lifecycle + perception self-test
./dist/SlimSkydive.app/Contents/MacOS/SlimSkydive --self-test

# Optional: launch in strict pure-GUI mode (disables local file/shell tools)
open ./dist/SlimSkydive.app --args --gui-only --debug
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
├── Sources/SlimSkydiveCore/     # UI-free domain core (geometry, grounding, tool schemas, streaming JSON, tracking, safety, memory, state)
├── Sources/SlimSkydive/         # macOS runtime (primary-display isolation, capture, AX + self-healing OCR, voice, router, workspace tools, actuation, HUD)
├── Sources/SlimSkydiveChecks/   # 124 deterministic headless checks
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
