const DEMOS = [
  {
    id: "shellgame2",
    src: "media/shellgame2.mp4",
    poster: "media/shellgame2-poster.jpg",
    duration: "4:50",
    size: "1080p · 16 MB",
    en: {
      tab: "Shell Game · Lv 2",
      tabSub: "Multi-round tracking",
      title: "Shell Game · Level 2 Continuous Tracking",
      desc: "Tracks rapid swaps on-device across multiple consecutive rounds, refusing to click whenever continuity is lost."
    },
    zh: {
      tab: "三仙归洞 · Lv 2",
      tabSub: "多轮连续追踪",
      title: "三仙归洞 · Level 2 连续多轮追踪",
      desc: "在端侧持续追踪高速交换并自动进入下一轮；一旦发现跟丢，立刻拦住盲点。"
    }
  },
  {
    id: "shellgame1",
    src: "media/shellgame1.mp4",
    poster: "media/shellgame1-poster.jpg",
    duration: "1:22",
    size: "1080p · 5.2 MB",
    en: {
      tab: "Shell Game · Lv 1",
      tabSub: "Canvas tracking & click",
      title: "Shell Game · Level 1 Single-Round Flow",
      desc: "Locks onto the revealed gem on a custom canvas, follows every swap locally, and clicks the winning cup once motion settles."
    },
    zh: {
      tab: "三仙归洞 · Lv 1",
      tabSub: "画布追踪与点击",
      title: "三仙归洞 · Level 1 单局完整闭环",
      desc: "在没有无障碍语义的画布界面里记住初始位置，端侧跟完交换过程，停稳后精准点击目标杯。"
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

const I18N = {
  en: {
    "nav.demos": "Demos",
    "nav.preview": "Preview",
    "nav.compare": "vs. Skydive",
    "nav.tech": "Design",
    "nav.architecture": "Architecture",
    "nav.quickstart": "Start",
    "nav.download": "v0.9.1",
    "hero.badge": "v0.9.1 · macOS 14+ · Swift 6 · MIT License",
    "hero.title": "A fast, open-source macOS desktop co-pilot that works with the model of your choice.",
    "hero.subtitle": "Speak normally or type a request. SlimSkydive watches your primary display, understands what is on screen, and works beside you at sub-second speed — while stepping out of the way the instant you speak over it or grab the mouse. Perception, motion tracking, grounding, and safety run locally on your Mac, leaving the cloud model free to swap between DeepSeek, Codex, OpenAI, Claude, Gemini, or local Ollama.",
    "hero.ctaDemos": "Watch 1080p Demos",
    "hero.ctaDownload": "Download v0.9.1",
    "hero.ctaSource": "Source on GitHub",
    "stats.e2e": "End-to-end turn latency",
    "stats.prewarm": "Extra perception wait when speaking",
    "stats.targets": "Grounded targets on canvas UIs",
    "stats.checks": "Headless invariant checks",
    "demos.eyebrow": "Recorded Demonstrations",
    "demos.title": "Unedited real-world screen recordings",
    "demos.subtitle": "Four 1080p 60 fps recordings with audio — continuous cup-tracking games, Chrome and arXiv paper workflows, and live VS Code collaboration.",
    "ui.eyebrow": "Interface Preview",
    "ui.title": "Quiet when you work, transparent when you inspect",
    "ui.subtitle": "Click any screenshot to inspect it at full resolution.",
    "ui.fig1": "<strong>Dynamic Capsule.</strong> Collapses to a compact, click-through bar during active voice sessions.",
    "ui.fig2": "<strong>Control Bar.</strong> Steady voice by default, an opt-in full-duplex toggle, and clear execution modes.",
    "ui.fig3": "<strong>Trace &amp; Latency Inspector (⌘D).</strong> Per-stage timing waterfall, annotated screen frame, and streamed model output.",
    "cmp.eyebrow": "Comparison",
    "cmp.title": "How it compares to OpenAI Skydive",
    "cmp.subtitle": "Based strictly on OpenAI's published Skydive documentation, the GPT-6.1 Terra System Card appendix, and static client metadata reviewed in docs/RESEARCH.md.",
    "cmp.thAxis": "Dimension",
    "cmp.thSky": "OpenAI Skydive",
    "cmp.thSlim": "SlimSkydive",
    "cmp.a1": "Targeting",
    "cmp.s1": "Continuous compressed video stream backed by a proprietary grounding model.",
    "cmp.o1": "Combines occlusion-aware Accessibility geometry, on-device OCR for sparse or canvas UIs, and zoomed crops before clicking small targets.",
    "cmp.a2": "Fast motion",
    "cmp.s2": "Observed server-side within video sampling limits and network latency.",
    "cmp.o2": "Tracked continuously on-device so the model reasons once the scene settles — with a confidence gate that blocks blind guesses.",
    "cmp.a3": "Context & causality",
    "cmp.s3": "Stateful cloud transceiver managing long-session video history.",
    "cmp.o3": "Compact multi-turn memory carrying only the most recent frame as an anchor, plus action receipts and structured before/after UI diffs.",
    "cmp.a4": "Stack & speed",
    "cmp.s4": "Custom inference stack, native audio tokens, and LiveKit WebRTC.",
    "cmp.o4": "Standard HTTP/2 streaming with perception and connection warm-up overlapped with speech, reaching 660–930 ms end to end across pluggable models.",
    "cmp.a5": "Safety & control",
    "cmp.s5": "Two-tier cloud safeguards and physical input preemption.",
    "cmp.o5": "Local password refusal, risky-action prompts, strict primary-display isolation, OS-level separation of real vs. synthetic input, and a full trace inspector.",
    "hl.eyebrow": "How It's Designed",
    "hl.title": "Architecture choices and the tradeoffs behind them",
    "hl.subtitle": "Most of the interesting work in a desktop assistant happens outside the model prompt.",
    "hl.c1t": "Observe locally, reason occasionally",
    "hl.c1d": "Desktops move at 30–60 fps while cloud vision models respond at roughly 0.5–1.5 Hz. SlimSkydive runs continuous observation and motion tracking on the Mac and wakes the model only when you speak or a moving scene settles. The deliberate tradeoff is scope: it excels at desktop work, turn-based tasks, and fast local tracking followed by a single decision, rather than 60 fps reflex action games.",
    "hl.c2t": "Refuse to guess when continuity breaks",
    "hl.c2d": "Vision models rarely admit they lost track. When an animation blurs, frames drop, or an object passes behind another, they still emit a plausible coordinate. SlimSkydive separates confidence in what was observed from planning what to click next, pausing for a fresh look whenever continuity is uncertain.",
    "hl.c3t": "Ground structurally, then check visually",
    "hl.c3d": "Accessibility elements are clipped against real WindowServer occlusion to find each control's largest clickable surface; sparse and canvas regions run on-device OCR in parallel; small ambiguous targets zoom in before committing. Every next frame also marks where the previous click actually landed so the model can correct misses visually.",
    "hl.c4t": "Keep memory compact and causal",
    "hl.c4d": "Genuine multi-turn history avoids single-frame amnesia without piling up screenshots: only the preceding turn stays as a compact visual anchor. Read-only inspection stays separate from actions that change the screen, and each step returns an action receipt alongside a structured before/after UI diff.",
    "hl.c5t": "Parallelize the critical path — and wait on WebRTC",
    "hl.c5d": "When frames and audio already share process memory and the model speaks HTTP/2 image-text streaming, wrapping them in RTP encoding and jitter buffers only adds latency. SlimSkydive overlaps perception and connection warm-up with speech instead, reserving WebRTC for native end-to-end audio/video models.",
    "hl.c6t": "Put the user ahead of every in-flight task",
    "hl.c6d": "Monotonic generation numbers invalidate stale plans the moment the screen or your intent shifts. Physical input is tagged separately from synthetic events at the OS level, so the assistant never interrupts itself — while stop words, double-Esc, or a sharp move of the mouse take over locally with zero network round-trip.",
    "hl.c7t": "Ground local voice in what's on screen",
    "hl.c7d": "On-device speech keeps audio private and fast, though it can stumble on jargon and homophones. SlimSkydive feeds visible screen labels and phonetic alternatives into intent resolution and defaults to steady turn-taking, with full-duplex listening opt-in. Short, isolated cross-language commands still trail native audio-token models — noted openly on the roadmap — while core geometry, occlusion, tracking, safety, and state stay isolated in a UI-free Swift module verified by 101 headless checks.",
    "arch.eyebrow": "System Architecture",
    "arch.title": "Closed loop and clean separation of concerns",
    "arch.subtitle": "Pure domain logic stays decoupled from macOS runtime services. Implementation constants and module details live in ARCHITECTURE.md.",
    "arch.hlLabel": "High-Level Loop",
    "arch.hlUser": "User",
    "arch.hlUserSub": "Voice / Mouse / Stop",
    "arch.hlScreen": "Primary Display",
    "arch.hlScreenSub": "Frames + semantic tree",
    "arch.hlPerceive": "Local Perception",
    "arch.hlPerceiveSub": "AX + OCR + tracking",
    "arch.hlBrain": "Planner",
    "arch.hlBrainSub": "Multi-turn + any VLM",
    "arch.hlSafety": "Gates",
    "arch.hlSafetySub": "Safety + confidence",
    "arch.hlExec": "Execution",
    "arch.hlExecSub": "Native input + HUD",
    "arch.hlReturn": "Feedback: Executed actions immediately update the primary display; spoken stops, double-Esc, or sharp mouse movement reclaim control locally without a cloud round-trip.",
    "arch.thLayer": "Layer",
    "arch.thRole": "Responsibility",
    "arch.l1": "1. Input & Isolation",
    "arch.r1": "Continuous microphone with streaming ASR and screen-context grounding; low-overhead primary-display capture with change gating; physical vs. synthetic input arbitration and emergency stop handling.",
    "arch.l2": "2. Perception & Motion",
    "arch.r2": "Accessibility tree with Z-order occlusion geometry; parallel on-device OCR for sparse or canvas UIs; versioned target store; annotated frames with last-click feedback; continuous local motion and continuity tracking.",
    "arch.l3": "3. Planning & Memory",
    "arch.r3": "Bounded multi-turn session state with structured before/after UI diffs and loop suppression; streaming model router supporting DeepSeek, Codex, OpenAI, Claude, Gemini, OpenAI-compatible endpoints, and local Ollama.",
    "arch.l4": "4. Gates & Execution",
    "arch.r4": "Local password refusal and risky-action confirmations; confidence gate against blind clicks; generation-fenced execution; IME-immune native input; click-through capsule HUD and ⌘D trace inspector.",
    "bench.eyebrow": "Performance",
    "bench.title": "Typical latency on Apple Silicon",
    "bench.subtitle": "Measured with the default DeepSeek V4.1 Flash SSE endpoint (thinking disabled). Cloud VLMs run at roughly 0.5–1.5 Hz — well-suited to desktop collaboration and tracked single decisions, not 60 fps reflex games.",
    "bench.thStage": "Stage",
    "bench.thRel": "Relative",
    "bench.thTime": "Typical",
    "bench.thNote": "Notes",
    "bench.r1": "Speech endpoint → final transcript",
    "bench.n1": "Streamed while speaking",
    "bench.r2": "Perception (Accessibility + OCR)",
    "bench.n2": "Prewarmed during speech",
    "bench.r3": "Model TTFT + streamed action plan",
    "bench.n3": "Prewarmed connection, compact early-stop output",
    "bench.r4": "Safety gate + native actuation",
    "bench.n4": "Click, hotkey, scroll, or IME-immune text input",
    "bench.rTotal": "End to end (speech end → action done)",
    "bench.nTotal": "Sub-second interactive loop",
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
    "nav.tech": "架构思路",
    "nav.architecture": "系统架构",
    "nav.quickstart": "快速开始",
    "nav.download": "v0.9.1",
    "hero.badge": "v0.9.1 · macOS 14+ · Swift 6 · MIT 协议",
    "hero.title": "开源、原生的 macOS 实时桌面协作助手——自由选择你信任的模型。",
    "hero.subtitle": "打开会话后，它持续听你说话、观察你的主屏幕，以亚秒级的响应与你并肩操作电脑；当你随时开口改口或挪动鼠标时，它会立刻让出控制权。感知、运动追踪、界面定位和安全护栏全部留在 Mac 本机，云端模型可以在 DeepSeek、Codex、OpenAI、Claude、Gemini 或本地 Ollama 之间随时切换。",
    "hero.ctaDemos": "观看 1080p 演示",
    "hero.ctaDownload": "下载 v0.9.1",
    "hero.ctaSource": "GitHub 源码",
    "stats.e2e": "端到端单轮延迟",
    "stats.prewarm": "说话期预热额外等待",
    "stats.targets": "画布界面可提取目标数",
    "stats.checks": "无界面不变量检查",
    "demos.eyebrow": "实拍演示",
    "demos.title": "未剪辑的真实桌面录屏",
    "demos.subtitle": "四段 1080p 60 fps 带声录屏，覆盖三仙归洞连续追踪、Chrome 与 arXiv 论文阅读，以及 VS Code 实时协作。",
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
    "cmp.o1": "融合遮挡感知的无障碍树几何、端侧 OCR 与局部放大，兼顾原生应用与画布界面。",
    "cmp.a2": "高速动态",
    "cmp.s2": "在云端视频采样频率与网络往返范围内观察画面变化。",
    "cmp.o2": "本机持续追踪运动变化，画面停稳后再交由模型决策；没看清时主动拦住盲点。",
    "cmp.a3": "记忆与因果",
    "cmp.s3": "闭源有状态云端服务管理长会话视频上下文。",
    "cmp.o3": "轻量的多轮对话记忆：只保留紧邻上一轮的缩略图，每步附带动作回执与 UI 前后变化。",
    "cmp.a4": "协议与速度",
    "cmp.s4": "定制推理栈、原生音频 Token 与 LiveKit WebRTC。",
    "cmp.o4": "基于标准 HTTP/2 流式接口，把感知与建连藏进说话期，端到端 660–930 ms，模型可热切换。",
    "cmp.a5": "安全与掌控",
    "cmp.s5": "云端双层审核与物理输入抢占。",
    "cmp.o5": "本机拒填密码、高危操作必拦确认、主屏隔离、系统级区分物理与合成输入，并开放全链路 Trace。",
    "hl.eyebrow": "架构思路与取舍",
    "hl.title": "真正决定体验的，往往不在 Prompt 里",
    "hl.subtitle": "客户端如何处理时间、不确定性和控制权，以及我们为此主动接受的边界。",
    "hl.c1t": "观察留在本地，推理只在关键时刻发生",
    "hl.c1d": "桌面以每秒 30 到 60 帧变化，云端视觉模型的决策频率大约在 0.5 到 1.5 Hz。SlimSkydive 把连续采集与运动追踪留在 Mac 本机，只在你开口或动态停稳时唤醒模型。它擅长日常桌面协作、回合制操作和“本地盯全程、最后做一次判断”的任务，而不是 60 fps 的高频反射动作游戏。",
    "hl.c2t": "没看清的时候，不让模型猜",
    "hl.c2d": "多模态模型很少承认自己跟丢了。一旦动画糊帧、遮挡或掉帧，它依然会吐出一个看起来合理的坐标。SlimSkydive 把“是否看清过程”和“打算点哪里”拆成独立判断，观测连续性不足时直接拦住点击，宁可重新观察。",
    "hl.c3t": "结构化定位优先，再用视觉兜底和纠偏",
    "hl.c3d": "无障碍元素结合真实的 WindowServer 遮挡算出最大可点区域，控件稀疏的区域并行跑端侧 OCR，太小的目标先放大再点。下一帧还会标出上一拍点击的真实落点，即便面对纯图标或画布界面，模型也能一眼看出偏差并自己修回来。",
    "hl.c4t": "让记忆既连贯，又足够轻",
    "hl.c4d": "多轮会话能避免单帧失忆，同时只把紧邻上一轮画面留作压缩参照，更早的图片自动剥离。只读观察和改变界面的动作彼此分离，每步都回传动作回执和结构化 UI 差分，让系统清楚刚才那一步是否真的生效。",
    "hl.c5t": "把关键路径做并行，而不是盲目套 WebRTC",
    "hl.c5d": "当后端是 HTTP/2 图文流式接口、画面与音频本就在同一进程内存里时，硬包一层 RTP 编解码和抖动缓冲只会平白增加延迟。SlimSkydive 趁说话期并行预热感知与连接；WebRTC 更适合等对接端到端原生音视频模型时再引入。",
    "hl.c6t": "让用户的控制权永远排在第一",
    "hl.c6d": "单调递增的代际标记会在画面变化或用户改口时立刻作废旧计划。合成事件在系统层带独立标识，不会把自己误判成用户操作；开口喊停、双击 Esc 或大幅移鼠都能在本地瞬间接管，无需等云端往返。",
    "hl.c7t": "用屏幕上下文帮语音消歧",
    "hl.c7d": "端侧语音识别兼顾隐私和速度，但容易把专业词和短口令听成同音字。SlimSkydive 会把当前屏幕可见文字与候选发音一起交给意图解析；默认稳态轮次，全双工保留为实验开关。跨语种孤立短指令目前仍弱于原生音频模型，已列入后续方向。底层几何、遮挡、追踪、安全与状态机均收拢在零 UI 领域核心里，由 101 项无界面检查守住。",
    "arch.eyebrow": "系统架构",
    "arch.title": "清晰分层的闭环设计",
    "arch.subtitle": "纯领域核心与 macOS 运行时完全解耦，参数常量与模块职责详见 ARCHITECTURE.md。",
    "arch.hlLabel": "高层闭环总览",
    "arch.hlUser": "用户",
    "arch.hlUserSub": "语音 / 键鼠 / 急停",
    "arch.hlScreen": "Mac 主屏",
    "arch.hlScreenSub": "画面帧 + 语义树",
    "arch.hlPerceive": "端侧感知",
    "arch.hlPerceiveSub": "无障碍 + OCR + 追踪",
    "arch.hlBrain": "规划层",
    "arch.hlBrainSub": "多轮会话 + 任意 VLM",
    "arch.hlSafety": "门控层",
    "arch.hlSafetySub": "安全 + 置信度",
    "arch.hlExec": "执行层",
    "arch.hlExecSub": "原生输入 + HUD",
    "arch.hlReturn": "反馈闭环：动作执行后立即更新主屏；开口喊停、双击 Esc 或大幅移动鼠标均在本地瞬间接管，不经云端往返。",
    "arch.thLayer": "层级",
    "arch.thRole": "核心职责",
    "arch.l1": "1. 输入与隔离",
    "arch.r1": "持续拾音、流式 ASR 与屏幕语境消歧；低开销主屏采集与变化门控；物理与合成输入仲裁及急停响应。",
    "arch.l2": "2. 感知与运动",
    "arch.r2": "无障碍树与 Z-Order 遮挡几何；稀疏及画布界面并行端侧 OCR；版本化目标库；标注帧与落点回显；端侧连续运动追踪。",
    "arch.l3": "3. 规划与记忆",
    "arch.r3": "有界多轮会话、结构化 UI 前后差分与防循环；流式模型路由支持 DeepSeek、Codex、OpenAI、Claude、Gemini、兼容接口与本地 Ollama。",
    "arch.l4": "4. 门控与执行",
    "arch.r4": "本机密码拒填与高危确认；盲点置信门控；代际执行门控；输入法免疫原生输入；穿透式胶囊 HUD 与 ⌘D 调试看板。",
    "bench.eyebrow": "性能表现",
    "bench.title": "Apple Silicon 典型实测耗时",
    "bench.subtitle": "默认 DeepSeek V4.1 Flash SSE 接口（thinking: disabled）。云端 VLM 典型频率约 0.5–1.5 Hz，适合桌面协作与追踪后单次决策，不适用于 60 fps 反射动作游戏。",
    "bench.thStage": "阶段",
    "bench.thRel": "占比参考",
    "bench.thTime": "典型耗时",
    "bench.thNote": "说明",
    "bench.r1": "语音停顿 → 最终转写收敛",
    "bench.n1": "说话期间同步流式转写",
    "bench.r2": "屏幕感知（无障碍树 + OCR）",
    "bench.n2": "与说话过程并行预热",
    "bench.r3": "模型首字延迟与流式规划",
    "bench.n3": "预热长连接，紧凑输出早停",
    "bench.r4": "本地安全门控与桌面执行",
    "bench.n4": "点击、快捷键、滚动及输入法免疫文本输入",
    "bench.rTotal": "端到端（说完话 → 动作完成）",
    "bench.nTotal": "亚秒级交互闭环",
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
    if (dict[key]) el.innerHTML = dict[key];
  });

  selectDemo(currentDemoId, false);
}

document.getElementById("langToggle").addEventListener("click", () => {
  applyLanguage(currentLang === "en" ? "zh" : "en");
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
