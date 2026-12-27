const DEMOS = [
  {
    id: "samsung-ppt",
    src: "media/samsung-ppt.mp4",
    poster: "media/samsung-ppt-poster.jpg",
    duration: "4:59",
    size: "1080p · 19 MB",
    en: {
      tab: "Samsung IR → WPS PPT",
      tabSub: "Cross-app financial deck",
      title: "Samsung IR → WPS Financial Deck (2020–2026)",
      desc: "One-take voice workflow across Chrome Incognito and local WPS Office: researches official Samsung Electronics IR financials and builds a 4-slide deck with a 4×8 table, native clustered column chart, and executive takeaways."
    },
    zh: {
      tab: "三星财报 → WPS PPT",
      tabSub: "跨应用长流程制表出图",
      title: "跨应用长流程：三星电子 2020–2026 财报 PPT",
      desc: "一镜到底自然语音：Chrome 无痕查三星官网 IR 历史财报，再切到本地 WPS 制作 4 页排版规范 PPT（居中封面、4×8 官方数据表、原生柱状图与标题、三段结论）。"
    }
  },
  {
    id: "shellgame-en",
    src: "media/shellgame-en.mp4",
    poster: "media/shellgame-en-poster.jpg",
    duration: "1:10",
    size: "1080p · 7.1 MB",
    en: {
      tab: "Shell Game · English",
      tabSub: "4/4 Lv 1 clear → Lv 2",
      title: "Shell Game · Pure-English Voice (Lv 1 → Lv 2)",
      desc: "Pure-English voice session with bilingual Dynamic Island UI: tracks every swap locally for a 4/4 flawless Level 1 clear (60 pts, full hearts), detects the Level Complete modal into Level 2, and stops on voice command."
    },
    zh: {
      tab: "纯英文三仙归洞",
      tabSub: "4/4 满血通关 Lv 1 → Lv 2",
      title: "纯英文语音 · 三仙归洞 Lv 1 → Lv 2 满血通关",
      desc: "纯英文语音与英文灵动岛状态：端侧连续追踪高速交换，4/4 零失误通关 Lv 1（60 分满血），自动识别过关弹窗切入 Lv 2，并响应英文语音即时叫停。"
    }
  },
  {
    id: "osworld2-expenseflow",
    src: "media/osworld2-expenseflow.mp4",
    poster: "media/osworld2-expenseflow-poster.jpg",
    duration: "1:06",
    size: "1080p · 6.4 MB",
    en: {
      tab: "OSWorld2 · ExpenseFlow",
      tabSub: "Multi-tab audit (8/8 PASS)",
      title: "OSWorld2 · Corporate Travel Reimbursement Audit",
      desc: "Reads the reimbursement policy, cross-checks MailHub memos and ChaseBank statements to exclude refunded/personal charges, fills 3 itemized lines with matching PDF receipts ($888.70), and passes 8/8 evaluator checks."
    },
    zh: {
      tab: "OSWorld2 · 差旅报销",
      tabSub: "跨页对账提单（8/8 通过）",
      title: "OSWorld2 · ExpenseFlow 差旅报销多页核验",
      desc: "按报销教程跨 MailHub 邮箱与 ChaseBank 银行对账单核对有效开销，自动剔除退款与私人消费，填写 3 项明细并匹配 PDF 票据提交（$888.70，8/8 评估全通过）。"
    }
  },
  {
    id: "osworld2-sre-p1",
    src: "media/osworld2-sre-p1.mp4",
    poster: "media/osworld2-sre-p1-poster.jpg",
    duration: "0:58",
    size: "1080p · 5.7 MB",
    en: {
      tab: "OSWorld2 · SRE P1",
      tabSub: "Incident triage (7/7 PASS)",
      title: "OSWorld2 · Production P1 Incident Triage",
      desc: "Correlates Incident Runbook, CloudOps Alerts, and live TeamChat updates to override an early misdiagnosis, applies the verified root cause, rollback target (v4.12.1), and kubectl mitigation command, and resolves INC-2091 (7/7 PASS)."
    },
    zh: {
      tab: "OSWorld2 · SRE P1 排障",
      tabSub: "线上故障闭环（7/7 通过）",
      title: "OSWorld2 · SRE P1 生产故障排查与工单闭环",
      desc: "串联故障手册、CloudOps 告警与 TeamChat 最新排查进展，推翻早期误判并准确填入根因、回滚版本（v4.12.1）与 kubectl 缓解命令，完成 INC-2091 结单（7/7 评估全通过）。"
    }
  },
  {
    id: "chrome",
    src: "media/chrome.mp4",
    poster: "media/chrome-poster.jpg",
    duration: "4:11",
    size: "1080p · 19 MB",
    en: {
      tab: "Chrome & PDF",
      tabSub: "Web search & arXiv paper",
      title: "Chrome Browsing & Paper Reading",
      desc: "Voice-driven search, screen-context correction for spoken terms, multi-turn scrolling, and reading Attention Is All You Need."
    },
    zh: {
      tab: "Chrome & PDF 论文",
      tabSub: "网页检索与论文阅读",
      title: "Chrome 网页浏览与 arXiv 论文协作",
      desc: "语音发起检索，借助屏幕语境消解口语歧义，多轮连续翻页并定位 Attention Is All You Need 论文内容。"
    }
  },
  {
    id: "vscode",
    src: "media/vscode.mp4",
    poster: "media/vscode-poster.jpg",
    duration: "1:27",
    size: "1080p · 5.4 MB",
    en: {
      tab: "VS Code",
      tabSub: "Navigation & live typing",
      title: "VS Code Navigation & Live Coding",
      desc: "Hybrid Accessibility and on-device visual perception inside the editor, paired with click-through visual cues and IME-immune text input."
    },
    zh: {
      tab: "VS Code 编程",
      tabSub: "导航与实时输入",
      title: "VS Code 实时导航与代码编写",
      desc: "结合无障碍语义与端侧视觉定位编辑器控件，配合穿透式状态引导与不受输入法干扰的文本输入。"
    }
  }
];

const LAYER_DETAILS = {
  all: {
    en: ["ALL LAYERS", "Pure domain logic (geometry, grounding, tool schemas, two-tier memory, safety, and state) lives in UI-free SlimSkydiveCore, verified by 124 headless checks and decoupled from runtime services."],
    zh: ["全部层级", "纯领域逻辑（几何、定位、工具契约、双层记忆、安全与状态机）收敛在零 UI 依赖的 SlimSkydiveCore，由 124 项无界面检查守住，与系统运行时完全解耦。"]
  },
  "1": {
    en: ["01 · INPUT & ISOLATION", "Bilingual streaming voice grounded in visible screen text; strict primary-display isolation excluding the assistant's own overlays; OS-level input tagging keeps physical stops and takeover at 0 ms."],
    zh: ["01 · 输入与隔离", "中英双语流式语音结合屏幕语境消歧；严格锁定主屏并剔除助手自身窗口；系统级区分物理与合成输入，确保急停与手动接管在本地 0 ms 生效。"]
  },
  "2": {
    en: ["02 · PERCEPTION & MOTION", "Occlusion-aware Accessibility geometry merges with on-device OCR and visual targeting under one numbered target model, while local 30 fps tracking watches fast motion and marks where the last click landed (⊕)."],
    zh: ["02 · 感知与运动", "遮挡感知的无障碍树与端侧 OCR、视觉定位统一到同一套编号目标模型；端侧 30 fps 持续追踪动态画面，并在下一帧标出上一拍真实落点（⊕）。"]
  },
  "3": {
    en: ["03 · MEMORY & PLANNING", "Two-tier memory pairs lightweight working turns (N−1 visual anchor, receipts, UI diffs) with persistent session conclusions and cycle detection. Unified native streaming tool calling routes across 7 cloud and local providers."],
    zh: ["03 · 记忆与规划", "双层记忆把轻量单步工作上下文（N−1 缩略图、回执、UI 差分）与跨任务持久结论分离，并内置循环检测；统一原生流式工具调用覆盖 7 类云端与本地模型。"]
  },
  "4": {
    en: ["04 · GATES & EXECUTION", "Local credential refusal, risky-action confirmation, confidence gating, and monotonic generation fences guard every dispatch — driving IME-immune GUI actions, bounded local tools, and the bilingual auto-retracting capsule HUD."],
    zh: ["04 · 门控与执行", "本机凭据拒填、高危确认、置信门控与单调代际水位线守住每次落手；统一驱动输入法免疫的桌面操控、受限本地工具与可自动收回的双语灵动胶囊。"]
  }
};

const I18N = {
  en: {
    "nav.demos": "Demos",
    "nav.preview": "Preview",
    "nav.compare": "vs. Skydive",
    "nav.tech": "Mechanisms",
    "nav.architecture": "Architecture",
    "nav.benchmarks": "Timing",
    "nav.download": "v0.9.1",
    "hero.badge": "v0.9.1 · Swift 6 Strict Concurrency · MIT",
    "hero.title": "A fast, open-source desktop co-pilot that works with the model of your choice.",
    "hero.subtitle": "Speak normally in English or Chinese, or type a request. SlimSkydive watches your primary display, understands what is on screen, and works beside you at sub-second speed — while stepping out of the way the instant you speak over it or grab the mouse. Perception, motion tracking, grounding, and safety run locally on your device, supporting both native streaming tool calling and a strict pure-GUI mode across DeepSeek, Codex, OpenAI, Claude, Gemini, or local Ollama.",
    "hero.ctaDemos": "Watch 1080p Demos",
    "hero.ctaArch": "Explore Architecture",
    "hero.ctaDownload": "Download v0.9.1",
    "spec.s1": "Local 30 fps / Cloud 0.5–1.5 Hz",
    "spec.s2": "Unified AX + Visual Grounding",
    "spec.s3": "Native Tool Calling · Hybrid or GUI-Only",
    "spec.s4": "UI-Free Swift 6 Core · 124 Checks",
    "stats.e2e": "End-to-end turn latency",
    "stats.prewarm": "Extra perception wait when speaking",
    "stats.targets": "Grounded targets on canvas UIs",
    "stats.providers": "Pluggable cloud & local providers",
    "demos.eyebrow": "Recorded Demonstrations",
    "demos.title": "Unedited real-world screen recordings",
    "demos.subtitle": "Six unedited 1080p recordings with audio — cross-app financial deck creation, English-voice cup tracking, OSWorld2 enterprise workflows, Chrome paper reading, and live VS Code collaboration.",
    "ui.eyebrow": "Interface Preview",
    "ui.title": "Quiet when you work, transparent when you inspect",
    "ui.subtitle": "Click any screenshot to inspect it at full resolution.",
    "ui.fig1": "<strong>Dynamic Capsule.</strong> Collapses to a compact, click-through bar during active voice sessions.",
    "ui.fig2": "<strong>Control Bar.</strong> Steady voice by default, an opt-in full-duplex toggle, and clear execution modes.",
    "ui.fig3": "<strong>Trace &amp; Latency Inspector (⌘D).</strong> Per-stage timing waterfall, annotated screen frame, and streamed model output.",
    "cmp.eyebrow": "System Comparison",
    "cmp.title": "How it compares to OpenAI Skydive",
    "cmp.subtitle": "Grounded strictly in OpenAI's published Skydive docs, the GPT-6.1 Terra System Card appendix, and static client metadata documented in docs/RESEARCH.md.",
    "cmp.thAxis": "Dimension",
    "cmp.thSky": "OpenAI Skydive",
    "cmp.thSlim": "SlimSkydive",
    "cmp.a1": "Targeting",
    "cmp.s1": "Continuous compressed video stream backed by a proprietary grounding model.",
    "cmp.o1": "Occlusion-aware Accessibility geometry, on-device OCR, and zoomed crops unified under one target model across native apps, custom suites, and web canvases.",
    "cmp.a2": "Fast motion",
    "cmp.s2": "Observed server-side within video sampling limits and network latency.",
    "cmp.o2": "Tracked locally at 30 fps so the model reasons once motion settles — with a confidence gate that blocks blind guesses.",
    "cmp.a3": "Context & causality",
    "cmp.s3": "Stateful cloud transceiver managing long-session video history.",
    "cmp.o3": "Two-tier memory: lightweight working turns (single N−1 visual anchor, receipts, UI diffs) plus persistent session facts for multi-app workflows.",
    "cmp.a4": "Execution & speed",
    "cmp.s4": "Custom inference stack, native audio tokens, and LiveKit WebRTC.",
    "cmp.o4": "Native streaming tool calling over standard HTTP/2 (hybrid or pure-GUI), reaching 660–930 ms end to end across pluggable models.",
    "cmp.a5": "Safety & control",
    "cmp.s5": "Two-tier cloud safeguards and physical input preemption.",
    "cmp.o5": "Primary-display isolation, local credential refusal, risky-action prompts, 0 ms physical takeover, and a full trace inspector.",
    "hl.eyebrow": "Core Mechanisms",
    "hl.title": "Engineering choices and the tradeoffs behind them",
    "hl.subtitle": "Most of the real difficulty in a desktop assistant lives outside the model prompt.",
    "mech.p1Title": "A. OCCLUSION + FREE SURFACE",
    "mech.p1Front": "front window",
    "mech.p1Blocked": "occluded center",
    "mech.p1Cap": "Hit largest unobstructed region",
    "mech.p2Title": "B. VISUAL PROPRIOCEPTION (⊕)",
    "mech.p2Last": "last click",
    "mech.p2Cap": "Next frame marks real landing spot",
    "mech.p3Title": "C. CONTINUITY → CONFIDENCE GATE",
    "mech.p3Pass": "ACT",
    "mech.p3Hold": "RE-OBSERVE",
    "mech.p3Cap": "Refuse blind clicks when track breaks",
    "hl.c1t": "Observe locally, reason on demand",
    "hl.c1d": "Desktops update at 30–60 fps while cloud vision models respond at roughly 0.5–1.5 Hz. SlimSkydive runs screen capture, change detection, and motion tracking on-device, waking the model only when you speak, a moving scene settles, or the screen transitions — built for everyday workflows and tracked visual decisions rather than 60 fps reflex games.",
    "hl.c2t": "Ground structurally, verify visually",
    "hl.c2d": "Accessibility elements are clipped against real window occlusion to locate each control's largest unobstructed hit area. When an app is custom-drawn, sparse, or canvas-based, on-device OCR and visual targeting fill the gap seamlessly under one numbered target model. Every next frame also marks where the last click landed (⊕), letting the model self-correct visually.",
    "hl.c3t": "Unify GUI and local tools in one loop",
    "hl.c3d": "Instead of bolting brittle JSON scripts onto a chat loop, desktop actions and bounded local workspace tools share one typed schema, one streaming tool-calling runtime, and one safety policy. Need strict visual-only automation? Flip a single flag (<code>--gui-only</code>) to restrict the assistant purely to GUI actions.",
    "hl.c4t": "Separate working turns from session memory",
    "hl.c4d": "Long cross-app tasks fail when screenshots pile up or early findings get evicted by step receipts. SlimSkydive splits memory in two: working turns keep only the preceding frame as a compact anchor alongside action receipts and UI diffs, while verified task conclusions persist across stages — paired with cycle detection to break dead-end loops early.",
    "hl.c5t": "Refuse to guess when continuity breaks",
    "hl.c5d": "Vision models rarely admit they lost track. When an animation blurs, frames drop, or an object moves behind another, they still emit a plausible coordinate. SlimSkydive separates confidence in what was observed from planning what to click next, pausing for a fresh look whenever continuity is uncertain.",
    "hl.c6t": "Keep the human ahead of every action",
    "hl.c6d": "Monotonic generation fences invalidate stale plans the instant the screen or your intent changes. Physical input is tagged separately from synthetic events at the OS level, so voice stops, double-Esc, or a sharp move of the mouse take over locally at 0 ms. Primary-display isolation, local credential refusal, and core invariants live in a UI-free Swift 6 module verified by 124 headless checks.",
    "arch.eyebrow": "System Blueprint",
    "arch.title": "Dual-timescale control loop",
    "arch.subtitle": "Select a layer to inspect how local real-time execution stays decoupled from interchangeable cloud or local models. Detailed module contracts live in ARCHITECTURE.md.",
    "arch.fAll": "All Layers",
    "arch.f1": "01 · Input",
    "arch.f2": "02 · Perception",
    "arch.f3": "03 · Memory & VLM",
    "arch.f4": "04 · Gates & Exec",
    "bp.zoneLocal": "SYSTEM 1 · ON-DEVICE · CONTINUOUS (30 FPS)",
    "bp.zoneCloud": "SYSTEM 2 · MODEL LAYER · ON-DEMAND (0.5–1.5 HZ)",
    "bp.bus": "0 ms local stop / takeover",
    "bp.eTargets": "targets + settled state",
    "bp.eVoice": "transcript + alts",
    "bp.ePlan": "tool calls",
    "bp.eLoop": "Display updates close the loop",
    "bp.n1t": "Input & Isolation",
    "bp.n1s1": "Bilingual Voice · Main Screen",
    "bp.n1s2": "Physical vs. Synthetic",
    "bp.n2t": "Perception & Motion",
    "bp.n2s1": "AX · Occlusion · Local OCR",
    "bp.n2s2": "Motion Tracker · ⊕ Feedback",
    "bp.n4at": "Deterministic Gates",
    "bp.n4as1": "Safety · Confidence · Cycle",
    "bp.n4as2": "Generation Fence",
    "bp.n4bt": "Execution & HUD",
    "bp.n4bs1": "GUI + Local Tools",
    "bp.n4bs2": "Capsule · ⌘D Trace",
    "bp.n3at": "Two-Tier Causal Memory",
    "bp.n3as": "Session facts · N−1 · UI diffs",
    "bp.n3bt": "Tool-Calling Model Router",
    "bp.n3bs": "DeepSeek · Codex · Claude · Ollama",
    "arch.dAllTitle": "ALL LAYERS",
    "arch.dAllBody": "Pure domain logic (geometry, grounding, tool schemas, two-tier memory, safety, and state) lives in UI-free SlimSkydiveCore, verified by 124 headless checks and decoupled from runtime services.",
    "arch.thLayer": "Layer",
    "arch.thPackage": "Boundary",
    "arch.thRole": "Technical Responsibility",
    "arch.l1": "1. Input & Isolation",
    "arch.r1": "Bilingual streaming ASR grounded in visible screen text; primary-display workspace isolation and capture; OS-level separation of physical vs. synthetic input for 0 ms local takeover.",
    "arch.l2": "2. Perception & Motion",
    "arch.r2": "Occlusion-clipped Accessibility tree merged with on-device OCR and visual target recovery; versioned target IDs; annotated frames with last-click feedback (⊕); continuous 30 fps local motion tracking.",
    "arch.l3": "3. Memory & Planning",
    "arch.r3": "Two-tier memory (working turns with UI diffs + persistent session conclusions) and cycle guard; unified native streaming tool calling (hybrid or --gui-only) across 7 cloud and local model providers.",
    "arch.l4": "4. Gates & Execution",
    "arch.r4": "Local credential refusal and risky-action confirmation; confidence gate and generation fence; native GUI actuation (IME-immune) + bounded local workspace tools; bilingual auto-retracting capsule HUD and ⌘D trace inspector.",
    "bench.eyebrow": "Critical-Path Timing",
    "bench.title": "How perception disappears behind speech",
    "bench.subtitle": "Measured on Apple Silicon with DeepSeek V4.1 Flash SSE (thinking disabled). When audio and frames already share local memory, overlapping perception and connection warm-up with speech beats wrapping HTTP/2 models in RTP/WebRTC — reserving WebRTC for native end-to-end audio/video models.",
    "bench.thLane": "Critical-Path Track",
    "bench.axisZero": "0ms (end)",
    "bench.thCost": "Added Wait",
    "bench.l1": "Voice & ASR",
    "bench.s1": "Streamed while speaking",
    "bench.speaking": "speaking",
    "bench.l2": "AX + ANE OCR",
    "bench.s2": "Overlapped prewarm",
    "bench.prewarm": "prewarmed",
    "bench.l3": "Connection / TLS",
    "bench.s3": "Kept warm before submit",
    "bench.warm": "warm pool",
    "bench.l4": "Model Inference",
    "bench.s4": "TTFT + compact early-stop",
    "bench.l5": "Gate + Actuation",
    "bench.s5": "Local checks + native input",
    "bench.lTotal": "End to End",
    "bench.sTotal": "Speech end → action done",
    "bench.lg1": "Hidden behind speech (0 ms added)",
    "bench.lg2": "Model TTFT",
    "bench.lg3": "Streamed action plan",
    "bench.lg4": "Local gate & native actuation",
    "qs.eyebrow": "Quick Start",
    "qs.title": "Try SlimSkydive",
    "qs.subtitle": "Requires macOS 14+ (macOS 26+ enables native SpeechAnalyzer) and Swift 6.0+. Keys live in macOS Keychain or ~/.env and are never logged.",
    "qs.c1Title": "Download Release (v0.9.1)",
    "qs.c2Title": "Build from Source",
    "qs.copy": "Copy",
    "qs.copied": "Copied",
    "qs.c1Note": "CI builds are ad-hoc signed; clear quarantine before first launch.",
    "qs.c2Note": "Supports DeepSeek, Codex, OpenAI, Claude, Gemini, OpenAI-compatible APIs, and local Ollama.",
    "qs.s1k": "Double-tap Esc",
    "qs.s1": "immediate local stop",
    "qs.s2k": "Sharp mouse move",
    "qs.s2": "instant manual takeover",
    "qs.s3k": "Password fields",
    "qs.s3": "refused locally",
    "qs.s4": "toggle HUD / text input"
  },
  zh: {
    "nav.demos": "实拍演示",
    "nav.preview": "界面预览",
    "nav.compare": "对比 Skydive",
    "nav.tech": "核心机制",
    "nav.architecture": "系统蓝图",
    "nav.benchmarks": "关键路径",
    "nav.download": "v0.9.1",
    "hero.badge": "v0.9.1 · Swift 6 严格并发 · MIT 协议",
    "hero.title": "开源、原生的实时桌面协作助手——自由选择你信任的模型。",
    "hero.subtitle": "打开会话后，它持续听你说话（支持中英双语）、观察你的主屏幕，以亚秒级的响应与你并肩操作电脑；当你随时开口改口或挪动鼠标时，它会立刻让出控制权。感知、运动追踪、界面定位和安全护栏全部留在本机，同时支持原生流式 Tool Calling 与 --gui-only 纯视觉模式，云端模型可在 DeepSeek、Codex、OpenAI、Claude、Gemini 或本地 Ollama 之间随时切换。",
    "hero.ctaDemos": "观看 1080p 演示",
    "hero.ctaArch": "查看系统蓝图",
    "hero.ctaDownload": "下载 v0.9.1",
    "spec.s1": "端侧 30 fps / 云端 0.5–1.5 Hz",
    "spec.s2": "无障碍 + 视觉统一界面定位",
    "spec.s3": "原生工具调用 · 混合 / 纯 GUI 双模式",
    "spec.s4": "零 UI 纯核心 · 124 项检查",
    "stats.e2e": "端到端单轮延迟",
    "stats.prewarm": "说话期预热额外等待",
    "stats.targets": "画布界面可提取目标数",
    "stats.providers": "可插拔云端与本地模型",
    "demos.eyebrow": "实拍演示",
    "demos.title": "未剪辑的真实桌面录屏",
    "demos.subtitle": "六段 1080p 带声实拍录屏：跨应用财报 PPT 制作、纯英文三仙归洞连续追踪、OSWorld2 企业级多页排障与报销核验、Chrome 论文阅读及 VS Code 实时协作。",
    "ui.eyebrow": "界面预览",
    "ui.title": "协作时足够安静，排查时完全透明",
    "ui.subtitle": "点击任意截图可放大查看原图。",
    "ui.fig1": "<strong>灵动胶囊。</strong> 语音协作期间自动收缩为可鼠标穿透的极简胶囊条。",
    "ui.fig2": "<strong>悬浮控制舱。</strong> 默认稳态语音，可按需开启全双工实验开关与不同协作模式。",
    "ui.fig3": "<strong>全链路耗时与调试看板（⌘D）。</strong> 实时查看分阶段耗时、输入标注帧与模型流式输出。",
    "cmp.eyebrow": "横向对比",
    "cmp.title": "与 OpenAI Skydive 的对比",
    "cmp.subtitle": "下表对 Skydive 的描述仅基于 OpenAI 公开资料、GPT-6.1 Terra System Card 附录及 docs/RESEARCH.md 中的本机静态线索。",
    "cmp.thAxis": "维度",
    "cmp.thSky": "OpenAI Skydive",
    "cmp.thSlim": "SlimSkydive",
    "cmp.a1": "界面定位",
    "cmp.s1": "连续压缩视频流配合专有定位模型。",
    "cmp.o1": "遮挡感知的无障碍树、端侧 OCR 与局部放大统一为一套编号目标模型，覆盖原生应用、自绘软件与网页画布。",
    "cmp.a2": "高速动态",
    "cmp.s2": "在云端视频采样频率与网络往返范围内观察画面变化。",
    "cmp.o2": "端侧 30 fps 持续追踪动态，画面停稳后再交由模型决策；没看清时主动拦住盲点。",
    "cmp.a3": "记忆与因果",
    "cmp.s3": "闭源有状态云端服务管理长会话视频上下文。",
    "cmp.o3": "双层因果记忆：单步保持轻量工作上下文（N−1 缩略图、回执、UI 差分），同时持久留存跨任务结论，支撑多应用长流程。",
    "cmp.a4": "执行与速度",
    "cmp.s4": "定制推理栈、原生音频 Token 与 LiveKit WebRTC。",
    "cmp.o4": "基于标准 HTTP/2 的原生流式工具调用（支持混合或纯 GUI 模式），端到端 660–930 ms，模型可热切换。",
    "cmp.a5": "安全与掌控",
    "cmp.s5": "云端双层审核与物理输入抢占。",
    "cmp.o5": "严格主屏隔离、本机凭据拒填、高危操作必拦确认、0 ms 物理接管，并开放全链路 Trace。",
    "hl.eyebrow": "核心技术机制",
    "hl.title": "真正决定体验的，往往不在 Prompt 里",
    "hl.subtitle": "客户端如何处理空间遮挡、时间连续性、延迟与控制权。",
    "mech.p1Title": "A. 遮挡剔除与最大净空",
    "mech.p1Front": "上层遮挡窗",
    "mech.p1Blocked": "被遮挡中心",
    "mech.p1Cap": "命中最大无遮挡可点区域",
    "mech.p2Title": "B. 视觉本体感觉（⊕）",
    "mech.p2Last": "上拍落点",
    "mech.p2Cap": "下一帧回显真实落点并自纠",
    "mech.p3Title": "C. 连续性 → 置信门控",
    "mech.p3Pass": "放行点击",
    "mech.p3Hold": "重新观察",
    "mech.p3Cap": "轨迹中断时拒绝盲点",
    "hl.c1t": "观察留在本地，推理按需唤醒",
    "hl.c1d": "桌面以每秒 30 到 60 帧变化，而云端视觉模型的决策频率约在 0.5 到 1.5 Hz。SlimSkydive 把连续采集、变化检测与运动追踪全部留在本机，只在你开口、动态停稳或界面切屏时唤醒模型——专为日常桌面协作与连续视觉判断设计，而非 60 fps 反射动作游戏。",
    "hl.c2t": "结构化定位优先，视觉兜底与纠偏",
    "hl.c2d": "无障碍元素结合真实窗口遮挡算出最大可点区域；遇到自绘办公软件、稀疏弹窗或网页画布时，端侧 OCR 与视觉定位无缝补位，统一纳入同一套编号目标模型。下一帧还会标出上一拍真实落点（⊕），让模型一眼看出偏差并自己修回来。",
    "hl.c3t": "GUI 操控与本地工具统一编排",
    "hl.c3d": "桌面键鼠动作与受限本机文件/命令工具共享同一套类型化工具契约、同一个流式工具调用循环和同一套安全护栏，而不是在聊天框外拼凑脆弱脚本。需要纯视觉 GUI 验证时，一个开关（<code>--gui-only</code>）即可只保留界面操作。",
    "hl.c4t": "工作记忆与会话记忆分层",
    "hl.c4d": "长流程跨应用任务最怕截图越攒越慢，或者早期调研结论被高频操作记录挤掉。SlimSkydive 将记忆拆成两层：单步工作上下文只留紧邻上一帧缩略图、动作回执和 UI 差分，已完成子任务的核验结论则跨阶段持久保留，并配合循环检测提前打断死胡同。",
    "hl.c5t": "没看清的时候，绝不让模型猜",
    "hl.c5d": "多模态模型很少承认自己跟丢了。一旦动画糊帧、遮挡或掉帧，它依然会给出一个看似合理的坐标。SlimSkydive 把“是否看清过程”与“打算点哪里”拆成独立判断，观测连续性不足时直接拦住点击、重新观察。",
    "hl.c6t": "让人的控制权永远排在最前",
    "hl.c6d": "单调递增的代际标记会在画面变化或你改口时立刻作废过期计划。系统层将物理输入与合成事件独立标识，喊停、双击 Esc 或大幅移鼠都能在本地 0 ms 接管。主屏隔离、本机凭据拒填与核心不变量全部收拢在零 UI 的 Swift 6 核心包中，由 124 项无界面检查守住。",
    "arch.eyebrow": "系统蓝图",
    "arch.title": "双时间尺度闭环拓扑",
    "arch.subtitle": "点击任意层级查看端侧实时环如何与可替换的云端/本地模型解耦。完整模块契约详见 ARCHITECTURE.md。",
    "arch.fAll": "全部层级",
    "arch.f1": "01 · 输入",
    "arch.f2": "02 · 感知",
    "arch.f3": "03 · 记忆与模型",
    "arch.f4": "04 · 门控与执行",
    "bp.zoneLocal": "SYSTEM 1 · 端侧 · 持续运行（30 FPS）",
    "bp.zoneCloud": "SYSTEM 2 · 模型层 · 按需唤醒（0.5–1.5 HZ）",
    "bp.bus": "0 ms 本地急停 / 接管总线",
    "bp.eTargets": "目标与停稳态",
    "bp.eVoice": "转写 + 候选发音",
    "bp.ePlan": "工具调用",
    "bp.eLoop": "主屏状态更新并闭环回流",
    "bp.n1t": "输入与隔离",
    "bp.n1s1": "双语语音 · 主屏幕",
    "bp.n1s2": "物理与合成事件分离",
    "bp.n2t": "感知与运动",
    "bp.n2s1": "AX · 遮挡裁剪 · 端侧 OCR",
    "bp.n2s2": "运动追踪 · ⊕ 落点反馈",
    "bp.n4at": "确定性门控",
    "bp.n4as1": "安全 · 置信 · 防循环",
    "bp.n4as2": "代际执行水位线",
    "bp.n4bt": "执行与 HUD",
    "bp.n4bs1": "GUI + 本地工具",
    "bp.n4bs2": "灵动胶囊 · ⌘D Trace",
    "bp.n3at": "双层因果记忆",
    "bp.n3as": "跨任务结论 · N−1 · UI 差分",
    "bp.n3bt": "工具调用模型路由",
    "bp.n3bs": "DeepSeek · Codex · Claude · Ollama",
    "arch.dAllTitle": "全部层级",
    "arch.dAllBody": "纯领域逻辑（几何、定位、工具契约、双层记忆、安全与状态机）收敛在零 UI 依赖的 SlimSkydiveCore，由 124 项无界面检查守住，与系统运行时完全解耦。",
    "arch.thLayer": "层级",
    "arch.thPackage": "模块边界",
    "arch.thRole": "技术职责",
    "arch.l1": "1. 输入与隔离",
    "arch.r1": "中英双语流式语音结合屏幕语境消歧；严格主屏隔离与采集；系统级物理与合成输入仲裁，确保 0 ms 本地急停与接管。",
    "arch.l2": "2. 感知与运动",
    "arch.r2": "遮挡裁剪的无障碍树融合端侧 OCR 与视觉目标补全；版本化目标编号；带上一拍落点（⊕）的标注帧；端侧 30 fps 连续运动追踪。",
    "arch.l3": "3. 记忆与规划",
    "arch.r3": "双层记忆（轻量单步 UI 差分 + 跨任务持久结论）与防循环；统一原生流式工具调用（混合或 --gui-only 模式），覆盖 7 类云端与本地模型。",
    "arch.l4": "4. 门控与执行",
    "arch.r4": "本机凭据拒填与高危确认；置信门控与代际水位线；输入法免疫的桌面操控与受限本地工具；可自动收回的双语灵动胶囊与 ⌘D 调试看板。",
    "bench.eyebrow": "关键路径时序",
    "bench.title": "感知耗时如何藏进说话过程",
    "bench.subtitle": "Apple Silicon + DeepSeek V4.1 Flash SSE（thinking: disabled）典型实测。画面与音频本就在同一进程内存里，趁说话期并行预热感知与长连接比硬包 WebRTC 更快；WebRTC 留给未来的原生端到端音视频模型。",
    "bench.thLane": "关键路径泳道",
    "bench.axisZero": "0ms（说完）",
    "bench.thCost": "关键路径耗时",
    "bench.l1": "语音与转写",
    "bench.s1": "说话期间同步流式转写",
    "bench.speaking": "说话中",
    "bench.l2": "AX + 端侧 OCR",
    "bench.s2": "并行预热",
    "bench.prewarm": "并行预热完成",
    "bench.l3": "长连接 / TLS",
    "bench.s3": "提交前保持预热",
    "bench.warm": "热连接池",
    "bench.l4": "模型推理",
    "bench.s4": "首字延迟 + 紧凑早停",
    "bench.l5": "门控 + 原生执行",
    "bench.s5": "本地核验 + 键鼠执行",
    "bench.lTotal": "端到端总计",
    "bench.sTotal": "说完话 → 动作完成",
    "bench.lg1": "隐藏在说话期内（不占关键路径）",
    "bench.lg2": "模型首字延迟 (TTFT)",
    "bench.lg3": "流式动作计划",
    "bench.lg4": "本地门控与原生执行",
    "qs.eyebrow": "快速开始",
    "qs.title": "体验 SlimSkydive",
    "qs.subtitle": "需要 macOS 14+（macOS 26+ 支持原生 SpeechAnalyzer）与 Swift 6.0+。密钥保存在 macOS 钥匙串或 ~/.env，绝不写入日志。",
    "qs.c1Title": "下载 Release (v0.9.1)",
    "qs.c2Title": "从源码编译",
    "qs.copy": "复制",
    "qs.copied": "已复制",
    "qs.c1Note": "CI 构建采用 Ad-hoc 签名，首次启动前清除隔离属性即可。",
    "qs.c2Note": "支持 DeepSeek、Codex、OpenAI、Claude、Gemini、OpenAI 兼容接口与本地 Ollama。",
    "qs.s1k": "连按两次 Esc",
    "qs.s1": "本地立即终止",
    "qs.s2k": "大幅移动鼠标",
    "qs.s2": "瞬间手动接管",
    "qs.s3k": "密码输入框",
    "qs.s3": "本机直接拒绝",
    "qs.s4": "切换控制舱 / 输入框"
  }
};

let currentLang = (() => {
  try {
    const saved = localStorage.getItem("slimskydive-lang");
    if (saved === "en" || saved === "zh") return saved;
  } catch (_) {}
  return (navigator.language || "").toLowerCase().startsWith("zh") ? "zh" : "en";
})();

let currentDemoId = DEMOS[0].id;
let activeLayer = "all";

function selectLayer(layer) {
  activeLayer = layer;
  const svg = document.getElementById("archSvg");
  svg.classList.toggle("has-filter", layer !== "all");

  svg.querySelectorAll(".arch-node").forEach((node) => {
    node.classList.toggle("is-active", layer !== "all" && node.dataset.layer === layer);
  });
  document.querySelectorAll(".layer-btn").forEach((btn) => {
    btn.classList.toggle("active", btn.dataset.layerFilter === layer);
  });
  document.querySelectorAll(".arch-table tbody tr").forEach((row) => {
    row.classList.toggle("is-active", layer !== "all" && row.dataset.layerRow === layer);
  });

  const detail = LAYER_DETAILS[layer] || LAYER_DETAILS.all;
  const [title, body] = detail[currentLang];
  const bar = document.getElementById("archDetail");
  bar.querySelector("strong").textContent = title;
  bar.querySelector("span").textContent = body;
}

function renderDemoTabs() {
  const wrap = document.getElementById("demoTabs");
  wrap.innerHTML = "";
  for (const demo of DEMOS) {
    const copy = demo[currentLang];
    const btn = document.createElement("button");
    btn.type = "button";
    btn.className = "demo-tab" + (demo.id === currentDemoId ? " active" : "");
    btn.setAttribute("role", "tab");
    btn.setAttribute("aria-selected", String(demo.id === currentDemoId));
    btn.innerHTML = `
      <div class="tab-thumb">
        <img src="${demo.poster}" alt="${copy.tab}" loading="lazy" />
        <span class="tab-dur">${demo.duration}</span>
      </div>
      <div class="tab-title">${copy.tab}</div>
      <div class="tab-sub">${copy.tabSub}</div>
    `;
    btn.addEventListener("click", () => selectDemo(demo.id, true));
    wrap.appendChild(btn);
  }
}

function selectDemo(id, autoplay) {
  const demo = DEMOS.find((d) => d.id === id) || DEMOS[0];
  currentDemoId = demo.id;
  const video = document.getElementById("demoVideo");
  const source = document.getElementById("demoSource");
  const copy = demo[currentLang];

  document.getElementById("demoTitle").textContent = copy.title;
  document.getElementById("demoDesc").textContent = copy.desc;
  document.getElementById("demoDuration").textContent = demo.duration;
  document.getElementById("demoSize").textContent = demo.size;

  if (source.getAttribute("src") !== demo.src) {
    video.pause();
    video.setAttribute("poster", demo.poster);
    source.setAttribute("src", demo.src);
    video.load();
  }
  if (autoplay) {
    video.play().catch(() => {});
  }
  renderDemoTabs();
}

function applyLanguage(lang) {
  currentLang = lang;
  document.documentElement.lang = lang === "zh" ? "zh-CN" : "en";
  try { localStorage.setItem("slimskydive-lang", lang); } catch (_) {}

  document.querySelectorAll(".lang-opt").forEach((el) => {
    el.classList.toggle("active", el.dataset.lang === lang);
  });

  const dict = I18N[lang];
  document.querySelectorAll("[data-i18n]").forEach((el) => {
    const key = el.getAttribute("data-i18n");
    if (!dict[key]) return;
    if (el.namespaceURI === "http://www.w3.org/2000/svg") {
      el.textContent = dict[key];
    } else {
      el.innerHTML = dict[key];
    }
  });

  selectLayer(activeLayer);
  selectDemo(currentDemoId, false);
}

document.getElementById("langToggle").addEventListener("click", () => {
  applyLanguage(currentLang === "en" ? "zh" : "en");
});

document.querySelectorAll(".layer-btn").forEach((btn) => {
  btn.addEventListener("click", () => selectLayer(btn.dataset.layerFilter));
});

document.querySelectorAll("#archSvg .arch-node").forEach((node) => {
  node.addEventListener("click", () => {
    const next = node.dataset.layer;
    selectLayer(activeLayer === next ? "all" : next);
  });
});

document.querySelectorAll(".arch-table tbody tr").forEach((row) => {
  row.addEventListener("click", () => {
    const next = row.dataset.layerRow;
    selectLayer(activeLayer === next ? "all" : next);
  });
});

document.querySelectorAll(".copy-btn").forEach((btn) => {
  btn.addEventListener("click", async () => {
    const text = btn.getAttribute("data-copy") || "";
    try {
      await navigator.clipboard.writeText(text);
      const dict = I18N[currentLang];
      btn.textContent = dict["qs.copied"];
      setTimeout(() => { btn.textContent = dict["qs.copy"]; }, 1600);
    } catch (_) {}
  });
});

const lightbox = document.getElementById("lightbox");
const lightboxImg = document.getElementById("lightboxImg");
document.querySelectorAll(".zoomable").forEach((img) => {
  img.addEventListener("click", () => {
    lightboxImg.src = img.src;
    lightboxImg.alt = img.alt;
    lightbox.hidden = false;
  });
});
function closeLightbox() { lightbox.hidden = true; lightboxImg.src = ""; }
document.getElementById("lightboxClose").addEventListener("click", closeLightbox);
lightbox.addEventListener("click", (e) => { if (e.target === lightbox) closeLightbox(); });
window.addEventListener("keydown", (e) => { if (e.key === "Escape" && !lightbox.hidden) closeLightbox(); });

applyLanguage(currentLang);
