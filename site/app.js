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
    en: ["ALL LAYERS", "Pure domain logic lives in SlimSkydiveCore (UI-free Swift 6, verified by 124 headless checks), decoupled from platform runtime services in SlimSkydive."],
    zh: ["全部层级", "纯领域逻辑收敛在零 UI 依赖的 SlimSkydiveCore（由 124 项无界面检查守住），与 SlimSkydive 中的平台运行时完全解耦。"]
  },
  "1": {
    en: ["01 · INPUT & ISOLATION", "Bilingual streaming microphone capture with screen-context grounding; strict primary-display isolation excluding the assistant's own overlays; OS-level tagging separates physical input from synthetic actions so stops and takeover work locally at 0 ms."],
    zh: ["01 · 输入与隔离", "中英双语流式麦克风拾音配合屏幕语境消歧；严格主屏隔离并在合成层剔除助手自身窗口；系统级标识区分物理输入与合成事件，急停与接管在本地 0 ms 生效。"]
  },
  "2": {
    en: ["02 · PERCEPTION & MOTION", "WindowServer Z-order occlusion clips Accessibility elements to their largest unobstructed clickable surface; sparse windows, custom dropdown popups, and unindexed web bands trigger self-healing on-device OCR (with automatic CPU fallback) and leaf-text promotion; local motion tracking watches fast swaps and marks the previous click's real landing spot."],
    zh: ["02 · 感知与运动", "结合 WindowServer 真实遮挡裁剪出无障碍控件的最大可点区域；稀疏窗口、自绘下拉弹窗与未索引网页区域自动触发带 CPU 回退的自愈 OCR 与叶文本提升；端侧连续运动追踪跟完高速变化，并在下一帧标出上一拍点击的真实落点。"]
  },
  "3": {
    en: ["03 · MEMORY & PLANNING", "Dual-layer multi-turn session retains the preceding turn as a compact visual anchor while persisting completed cross-task conclusions separately from high-frequency GUI receipts, backed by UI diffs and a 2–8 step periodic loop guard. Native streaming tool calling (including --gui-only mode) routes uniformly across DeepSeek, Codex, OpenAI, Claude, Gemini, OpenAI-compatible APIs, and local Ollama."],
    zh: ["03 · 记忆与规划", "双层多轮会话仅保留紧邻上一轮的轻量画面参照，同时将已完成任务的结论与高频操作回执分离持久化，配合 UI 差分与 2–8 步周期防循环守卫；原生流式 Tool Calling（含 --gui-only 纯视觉模式）统一路由至 DeepSeek、Codex、OpenAI、Claude、Gemini、兼容接口与本地 Ollama。"]
  },
  "4": {
    en: ["04 · GATES & EXECUTION", "Strict primary-display targeting; local policy refuses password fields and pauses risky actions for confirmation; confidence gate blocks blind clicks; generation numbers cancel stale work before dispatch; custom-canvas hover settle, hardware-Tab table typing, and IME-immune native input pair with the bilingual auto-retracting Dynamic Capsule."],
    zh: ["04 · 门控与执行", "严格锁定主屏执行；本机硬拒密码框并拦截高危操作等待确认；连续性中断时由置信门控拦住盲点；单调代际标记作废过期计划；自绘界面双帧悬停点击、硬件 Tab 填表与输入法免疫输入配合可自动收回的双语灵动胶囊。"]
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
    "spec.s2": "AX + Z-order + self-healing OCR",
    "spec.s3": "Streaming Tool Calling · --gui-only",
    "spec.s4": "UI-free Swift core · 124 checks",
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
    "cmp.o1": "Occlusion-aware Accessibility geometry, self-healing on-device OCR (with CPU fallback), sparse popup & unindexed canvas text promotion, and zoomed crops before clicking small targets.",
    "cmp.a2": "Fast motion",
    "cmp.s2": "Observed server-side within video sampling limits and network latency.",
    "cmp.o2": "Continuous local tracking wakes the model once the scene settles — with a confidence gate that blocks blind guesses.",
    "cmp.a3": "Context & causality",
    "cmp.s3": "Stateful cloud transceiver managing long-session video history.",
    "cmp.o3": "Dual-layer bounded memory: keeps only the preceding frame as a compact visual anchor alongside action receipts, UI diffs, durable cross-task conclusions, and a 2–8 step periodic loop guard.",
    "cmp.a4": "Stack & speed",
    "cmp.s4": "Custom inference stack, native audio tokens, and LiveKit WebRTC.",
    "cmp.o4": "Native streaming tool calling over HTTP/2 with perception and connection warm-up overlapped with speech: 660–930 ms end to end across pluggable models.",
    "cmp.a5": "Safety & control",
    "cmp.s5": "Two-tier cloud safeguards and physical input preemption.",
    "cmp.o5": "Local password refusal, risky-action prompts, strict primary-display isolation, optional --gui-only mode, OS-level separation of physical vs. synthetic input, and a full trace inspector.",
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
    "hl.c1t": "Observe locally, reason occasionally",
    "hl.c1d": "Desktops move at 30–60 fps while cloud vision models respond at roughly 0.5–1.5 Hz. SlimSkydive runs continuous observation and motion tracking on-device and wakes the model only when you speak or a moving scene settles. The deliberate tradeoff is scope: it excels at desktop work, turn-based tasks, and fast local tracking followed by a single decision, rather than 60 fps reflex action games.",
    "hl.c2t": "Refuse to guess when continuity breaks",
    "hl.c2d": "Vision models rarely admit they lost track. When an animation blurs, frames drop, or an object passes behind another, they still emit a plausible coordinate. SlimSkydive separates confidence in what was observed from planning what to click next, pausing for a fresh look whenever continuity is uncertain.",
    "hl.c3t": "Ground structurally, then check visually",
    "hl.c3d": "Accessibility elements are clipped against real WindowServer occlusion to find each control's largest clickable surface; sparse windows, custom dropdown popups, and unindexed web bands trigger self-healing on-device OCR (with automatic CPU fallback) and leaf-text promotion; small targets zoom in before committing. Custom-drawn apps use two-frame hover settle and hardware-Tab table entry, while every next frame marks where the previous click actually landed.",
    "hl.c4t": "Keep memory compact, durable, and causal",
    "hl.c4d": "A dual-layer multi-turn timeline avoids single-frame amnesia without piling up screenshots: visual state stays capped at the preceding turn while completed cross-task conclusions persist separately from high-frequency GUI receipts — keeping multi-app workflows grounded end to end. Each step returns an action receipt with a structured UI diff, backed by a 2–8 step periodic loop guard.",
    "hl.c5t": "Parallelize the critical path — and wait on WebRTC",
    "hl.c5d": "When frames and audio already share process memory and the model speaks HTTP/2 image-text streaming, wrapping them in RTP encoding and jitter buffers only adds latency. SlimSkydive overlaps perception and connection warm-up with speech instead, reserving WebRTC for native end-to-end audio/video models.",
    "hl.c6t": "Put the user ahead of every in-flight task",
    "hl.c6d": "Monotonic generation numbers invalidate stale plans the moment the screen or your intent shifts. Physical input is tagged separately from synthetic events at the OS level, so the assistant never interrupts itself — while stop words, double-Esc, or a sharp move of the mouse take over locally with zero network round-trip.",
    "hl.c7t": "Ground local voice in what's on screen",
    "hl.c7d": "On-device speech keeps audio private and fast, supporting bilingual English and Chinese interaction with bilingual Dynamic Island status and auto-retracting reply capsules. Visible screen labels and phonetic alternatives feed intent resolution under steady turn-taking by default, with full-duplex listening opt-in. Short, isolated cross-language commands still trail native audio-token models — noted openly on the roadmap — while core geometry, occlusion, tracking, tool schemas, cross-task memory, safety, and state stay isolated in a UI-free Swift 6 module verified by 124 headless checks.",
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
    "bp.ePlan": "action plan",
    "bp.eLoop": "Display updates close the loop",
    "bp.n1t": "Input & Isolation",
    "bp.n1s1": "Mic · Primary Display",
    "bp.n1s2": "Physical vs. Synthetic",
    "bp.n2t": "Perception & Motion",
    "bp.n2s1": "AX · Z-Order CSG · OCR",
    "bp.n2s2": "Flow Tracker · ⊕ Reticle",
    "bp.n4at": "Deterministic Gates",
    "bp.n4as1": "Safety · Confidence",
    "bp.n4as2": "Generation Fence",
    "bp.n4bt": "Execution & HUD",
    "bp.n4bs1": "IME-Immune Input",
    "bp.n4bs2": "Capsule · ⌘D Trace",
    "bp.n3at": "Causal Session Memory",
    "bp.n3as": "N−1 anchor · receipts · UI diffs",
    "bp.n3bt": "Streaming Model Router",
    "bp.n3bs": "DeepSeek · Codex · Claude · Ollama",
    "arch.dAllTitle": "ALL LAYERS",
    "arch.dAllBody": "Pure domain logic lives in SlimSkydiveCore (UI-free Swift 6, verified by 124 headless checks), decoupled from platform runtime services in SlimSkydive.",
    "arch.thLayer": "Layer",
    "arch.thPackage": "Boundary",
    "arch.thRole": "Technical Responsibility",
    "arch.l1": "1. Input & Isolation",
    "arch.r1": "Bilingual streaming microphone with screen-context grounding; strict primary-display capture with change gating; OS-level physical vs. synthetic input arbitration and emergency stop.",
    "arch.l2": "2. Perception & Motion",
    "arch.r2": "Accessibility tree clipped against real Z-order occlusion; self-healing on-device OCR with CPU fallback, sparse popup detection, and unindexed canvas text promotion; versioned target store; annotated frames with last-click marker; continuous local motion tracking.",
    "arch.l3": "3. Memory & Planning",
    "arch.r3": "Dual-layer bounded state (durable cross-task conclusions + structured UI diffs + 2–8 step periodic loop guard); native streaming tool calling (including --gui-only mode) across DeepSeek, Codex, OpenAI, Claude, Gemini, OpenAI-compatible endpoints, and local Ollama.",
    "arch.l4": "4. Gates & Execution",
    "arch.r4": "Strict primary-display isolation; local password refusal and risky-action confirmation; confidence gate against blind clicks; generation-fenced execution; custom-canvas hover settle, hardware-Tab table entry & IME-immune input; bilingual capsule HUD and ⌘D trace inspector.",
    "bench.eyebrow": "Critical-Path Timing",
    "bench.title": "How perception disappears behind speech",
    "bench.subtitle": "Measured on Apple Silicon with DeepSeek V4.1 Flash SSE (thinking disabled). Prewarm overlap while speaking is shown left of 0 ms; cloud VLMs run at ~0.5–1.5 Hz and are not built for 60 fps reflex action games.",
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
    "spec.s2": "AX + Z-Order 遮挡 + 自愈 OCR + 画布提升",
    "spec.s3": "流式 Tool Calling · 支持纯 GUI 模式",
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
    "cmp.o1": "融合遮挡感知的无障碍树几何、带 CPU 自动回退的自愈端侧 OCR、稀疏弹窗与未索引画布文本提升及局部放大，覆盖原生应用、自绘办公软件与现代前端页面。",
    "cmp.a2": "高速动态",
    "cmp.s2": "在云端视频采样频率与网络往返范围内观察画面变化。",
    "cmp.o2": "本机持续追踪运动变化，画面停稳后再交由模型决策；没看清时主动拦住盲点。",
    "cmp.a3": "记忆与因果",
    "cmp.s3": "闭源有状态云端服务管理长会话视频上下文。",
    "cmp.o3": "轻量的双层会话记忆：单步仅保留紧邻上一轮缩略图、动作回执与 UI 差分，同时持久留存跨任务结论并内置 2–8 步周期防循环守卫。",
    "cmp.a4": "协议与速度",
    "cmp.s4": "定制推理栈、原生音频 Token 与 LiveKit WebRTC。",
    "cmp.o4": "基于标准 HTTP/2 的原生流式 Tool Calling，把感知与建连藏进说话期，端到端 660–930 ms，模型可热切换。",
    "cmp.a5": "安全与掌控",
    "cmp.s5": "云端双层审核与物理输入抢占。",
    "cmp.o5": "本机拒填密码、高危操作必拦确认、严格主屏隔离、可选 --gui-only 纯视觉模式、系统级区分物理与合成输入，并开放全链路 Trace。",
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
    "hl.c1t": "观察留在本地，推理只在关键时刻发生",
    "hl.c1d": "桌面以每秒 30 到 60 帧变化，云端视觉模型的决策频率大约在 0.5 到 1.5 Hz。SlimSkydive 把连续采集与运动追踪留在本机，只在你开口或动态停稳时唤醒模型。它擅长日常桌面协作、回合制操作和“本地盯全程、最后做一次判断”的任务，而不是 60 fps 的高频反射动作游戏。",
    "hl.c2t": "没看清的时候，不让模型猜",
    "hl.c2d": "多模态模型很少承认自己跟丢了。一旦动画糊帧、遮挡或掉帧，它依然会吐出一个看起来合理的坐标。SlimSkydive 把“是否看清过程”和“打算点哪里”拆成独立判断，观测连续性不足时直接拦住点击，宁可重新观察。",
    "hl.c3t": "结构化定位优先，再用视觉兜底和纠偏",
    "hl.c3d": "无障碍元素结合真实的 WindowServer 遮挡算出最大可点区域；控件稀疏的窗口、自绘下拉弹窗与未索引网页区域自动触发带 CPU 回退的自愈端侧 OCR 与叶文本提升，太小的目标先放大再点。面对自绘办公软件自动采用双帧悬停稳态与硬件 Tab 填表，下一帧并继续标出上一拍真实落点以便纠偏。",
    "hl.c4t": "让记忆既连贯持久，又足够轻",
    "hl.c4d": "双层多轮会话避免单帧失忆且不堆叠历史图片：视觉锚点只留紧邻上一轮缩略图，已完成任务的结论则与高频操作回执分离持久化，让跨应用长流程全程不丢关键数据。每步附带动作回执与结构化 UI 差分，并内置 2–8 步周期防循环守卫。",
    "hl.c5t": "把关键路径做并行，而不是盲目套 WebRTC",
    "hl.c5d": "当后端是 HTTP/2 图文流式接口、画面与音频本就在同一进程内存里时，硬包一层 RTP 编解码和抖动缓冲只会平白增加延迟。SlimSkydive 趁说话期并行预热感知与连接；WebRTC 更适合等对接端到端原生音视频模型时再引入。",
    "hl.c6t": "让用户的控制权永远排在第一",
    "hl.c6d": "单调递增的代际标记会在画面变化或用户改口时立刻作废旧计划。合成事件在系统层带独立标识，不会把自己误判成用户操作；开口喊停、双击 Esc 或大幅移鼠都能在本地瞬间接管，无需等云端往返。",
    "hl.c7t": "用屏幕上下文帮语音消歧",
    "hl.c7d": "端侧语音识别兼顾隐私和速度，现已支持中英双语语音协作与双语灵动胶囊（含完成后自动收回）。系统将当前屏幕可见文字与候选发音一并交给意图解析，默认稳态轮次，全双工保留为实验开关。跨语种孤立短指令目前仍弱于原生音频模型，已列入后续方向。底层几何、遮挡、追踪、工具契约、跨任务记忆、安全与状态机均收拢在零 UI 领域核心里，由 124 项无界面检查守住。",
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
    "bp.ePlan": "动作计划",
    "bp.eLoop": "主屏状态更新并闭环回流",
    "bp.n1t": "输入与隔离",
    "bp.n1s1": "麦克风 · 主屏幕",
    "bp.n1s2": "物理与合成事件分离",
    "bp.n2t": "感知与运动",
    "bp.n2s1": "AX · Z-Order CSG · OCR",
    "bp.n2s2": "运动追踪 · ⊕ 落点准星",
    "bp.n4at": "确定性门控",
    "bp.n4as1": "安全护栏 · 置信门",
    "bp.n4as2": "代际执行水位线",
    "bp.n4bt": "执行与 HUD",
    "bp.n4bs1": "输入法免疫输入",
    "bp.n4bs2": "灵动胶囊 · ⌘D Trace",
    "bp.n3at": "因果会话记忆",
    "bp.n3as": "N−1 锚点 · 回执 · UI 差分",
    "bp.n3bt": "流式模型路由",
    "bp.n3bs": "DeepSeek · Codex · Claude · Ollama",
    "arch.dAllTitle": "全部层级",
    "arch.dAllBody": "纯领域逻辑收敛在零 UI 依赖的 SlimSkydiveCore（由 124 项无界面检查守住），与 SlimSkydive 中的平台运行时完全解耦。",
    "arch.thLayer": "层级",
    "arch.thPackage": "模块边界",
    "arch.thRole": "技术职责",
    "arch.l1": "1. 输入与隔离",
    "arch.r1": "中英双语持续拾音、流式 ASR 与屏幕语境消歧；严格主屏采集与变化门控；系统级物理与合成输入仲裁及急停响应。",
    "arch.l2": "2. 感知与运动",
    "arch.r2": "结合真实 Z-Order 遮挡裁剪的无障碍树；带 CPU 回退的自愈端侧 OCR、稀疏弹窗检测与未索引画布文本提升；版本化目标库；带落点回显的标注帧；端侧连续运动追踪。",
    "arch.l3": "3. 记忆与规划",
    "arch.r3": "双层多轮记忆（跨任务持久结论 + UI 前后差分 + 2–8 步周期防循环）；原生流式 Tool Calling（含 --gui-only 模式）覆盖 DeepSeek、Codex、OpenAI、Claude、Gemini、兼容接口与本地 Ollama。",
    "arch.l4": "4. 门控与执行",
    "arch.r4": "严格主屏隔离；本机密码拒填与高危确认；盲点置信门控；代际执行门控；自绘界面双帧悬停点击、硬件 Tab 填表与输入法免疫输入；双语灵动胶囊与 ⌘D 调试看板。",
    "bench.eyebrow": "关键路径时序",
    "bench.title": "感知耗时如何藏进说话过程",
    "bench.subtitle": "Apple Silicon + DeepSeek V4.1 Flash SSE（thinking: disabled）典型实测。0 ms 左侧示意说话期间的并行预热；云端 VLM 频率约 0.5–1.5 Hz，不适用于 60 fps 反射动作游戏。",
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
