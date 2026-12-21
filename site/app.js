const DEMOS = [
  {
    id: "shellgame2",
    src: "media/shellgame2.mp4",
    poster: "media/shellgame2-poster.jpg",
    duration: "4:50",
    size: "1080p · 16 MB",
    en: {
      tab: "Shell Game · Lv 2",
      tabSub: "Multi-round auto-tracking",
      title: "Shell Game · Level 2 Continuous Tracking",
      desc: "Multi-round AUTO_REARM with 2×2 regularized Lucas-Kanade optical flow, resting-frame re-anchoring, and epistemic blind-click blocking."
    },
    zh: {
      tab: "三仙归洞 · Lv 2",
      tabSub: "多轮连续自动追踪",
      title: "三仙归洞 · Level 2 连续多轮自动追踪",
      desc: "基于 2×2 正则化 Lucas-Kanade 光流相位分割、清洁静置帧重锚定、0ms AUTO_REARM 与认知盲点拦截完成连续多轮追踪。"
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
      desc: "Tracks an exposed gem reveal through co-planar canvas swaps and clicks the verified winning cup cleanly."
    },
    zh: {
      tab: "三仙归洞 · Lv 1",
      tabSub: "画布追踪与精准点击",
      title: "三仙归洞 · Level 1 完整观测闭环",
      desc: "在无无障碍树的 <canvas> 动态界面中锁定初始宝石，跨多轮高速交换后精准点击最终目标杯。"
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
      desc: "Voice-driven web navigation, cross-modal EntityGrounder hotword correction, multi-turn scrolling, and reading Attention Is All You Need."
    },
    zh: {
      tab: "Chrome & PDF 论文",
      tabSub: "网页检索与论文阅读",
      title: "Chrome 网页浏览与 arXiv 论文协作",
      desc: "语音驱动检索、跨模态 EntityGrounder 热词纠偏、多轮上下文翻页与 Attention Is All You Need 论文定位。"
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
      tabSub: "File ops & Unicode typing",
      title: "VS Code Navigation & Live Coding",
      desc: "IDE control with Accessibility + Vision hybrid sensing, CanopyOverlay visual feedback, and IME-immune direct Unicode input."
    },
    zh: {
      tab: "VS Code 编程",
      tabSub: "文件操作与代码输入",
      title: "VS Code 实时导航与代码编写",
      desc: "混合 AX + 端侧视觉感知 IDE 控件，配合 CanopyOverlay 呼吸边框与 IME 免疫的硬件 Unicode 文本输入。"
    }
  }
];

const I18N = {
  en: {
    "nav.compare": "vs. Skydive",
    "nav.demos": "Demos",
    "nav.tech": "Design",
    "nav.architecture": "Architecture",
    "nav.benchmarks": "Benchmarks",
    "nav.quickstart": "Build",
    "nav.download": "v0.9.1",
    "hero.badge": "v0.9.1 · macOS 14+ · Swift 6 Strict Concurrency · MIT License",
    "hero.title": "Real-time desktop co-piloting — without the closed model or video stack.",
    "hero.subtitle": "OpenAI Skydive proved real-time co-piloting works behind a proprietary model and WebRTC cloud stack. SlimSkydive moves hybrid grounding, 30 fps optical-flow tracking, causal memory, and deterministic safety to a native Swift 6 client — model-agnostic, sub-second, and auditable.",
    "hero.ctaDemos": "Watch 1080p Demos",
    "hero.ctaDownload": "Download Release (v0.9.1)",
    "hero.ctaSource": "Source on GitHub",
    "cmp.eyebrow": "Architectural Positioning",
    "cmp.title": "Skydive vs. SlimSkydive",
    "cmp.subtitle": "What OpenAI Skydive proved publicly, where closed stacks hit constraints, and how SlimSkydive solves each axis at the client layer.",
    "cmp.thAxis": "Axis",
    "cmp.thSky": "OpenAI Skydive (public / static clues)",
    "cmp.thSlim": "SlimSkydive (native client architecture)",
    "cmp.a1": "Grounding",
    "cmp.s1": "Continuous H.264 desktop video + keyframes, reliant on proprietary visual grounding (GPT-6.1 Terra).",
    "cmp.o1": "Hybrid 3-channel grounding: AXUIElement (Z-order culling + 2D CSG #IDs) → ANE Vision OCR → on-demand zoomed ROI.",
    "cmp.a2": "Time & Motion",
    "cmp.s2": "Cloud video ingestion observes transitions within network RTT and sampling rate limits.",
    "cmp.o2": "System 1 / System 2 split: local 30 fps CoW ring + Lucas-Kanade tracking wakes the VLM once; EpistemicGate blocks blind clicks.",
    "cmp.a3": "Memory & Causality",
    "cmp.s3": "Closed stateful cloud transceiver manages session video context and compaction.",
    "cmp.o3": "Model-agnostic messages[] (thumbnail only on N−1), immutable receipts, and structured UIElementDelta diffs.",
    "cmp.a4": "Latency & Openness",
    "cmp.s4": "Rebuilt serving stack, native audio tokens, and LiveKit WebRTC tied to one closed subscription.",
    "cmp.o4": "Speech-phase parallel prewarm + compact SSE + IME-immune input: 660–930 ms across DeepSeek, Codex, Claude, Gemini, or Ollama.",
    "cmp.a5": "Safety & Auditability",
    "cmp.s5": "Cloud two-tier safeguards and physical takeover with opaque internal policy.",
    "cmp.o5": "Deterministic local guardrails, CGMainDisplayID isolation, magic-tagged 0 ms double-Esc kill switch, ⌘D trace, and 101 frozen checks.",
    "stats.e2e": "End-to-end turn latency",
    "stats.tracking": "Optical-flow tracking ring",
    "stats.vit": "28×28 ViT-aligned upload",
    "stats.checks": "Deterministic contract checks",
    "demos.eyebrow": "Recorded Demonstrations",
    "demos.title": "Unedited real-world screen recordings",
    "demos.subtitle": "Four 1080p 60 fps recordings with audio — continuous canvas tracking, web research, and IDE interaction.",
    "hl.eyebrow": "Five Architectural Decisions",
    "hl.title": "First-principles design, not per-app patches",
    "hl.subtitle": "General OS window-server, optical-flow, memory, and safety invariants — plus an honest runtime boundary.",
    "p.p1t": "Zero Case-Specific Hacks",
    "p.p1d": "No hardcoded CSS selectors, app-specific click offsets, or finite filler word lists.",
    "p.p2t": "Primary-Display Invariant",
    "p.p2d": "Capture and synthetic input stay strictly inside CGMainDisplayID; secondary screens remain untouched.",
    "p.p3t": "Monotonic Frozen Core",
    "p.p3d": "AppKit-free SlimSkydiveCore is verified by 101 headless FROZEN-A~X regression checks on every release.",
    "hl.c1t": "30 fps Optical-Flow Tracking",
    "hl.c1d": "30s / 560 changed-frame zero-copy CoW buffer, causal watermarks (causalEpisodeFloorMs), per-X-band 2×2 regularized Lucas-Kanade flow separating vertical lifts from lateral/arc swaps, and resting-frame ±18px re-anchoring.",
    "hl.c2t": "Memory-Native Multi-Turn Loop",
    "hl.c2d": "Genuine messages[] threads retain only a 672×378 thumbnail on turn N−1 (older frames stripped). Read/write tool separation emits immutable semantic receipts and UIElementDelta diffs, with clearFirst support on single-line inputs.",
    "hl.c3t": "3-Channel ClickChannel & ViT Alignment",
    "hl.c3d": "Resolves AXUIElement (WindowServer Z-order culling + 2D CSG largest-free-surface solver) → ANE Vision ROI OCR (.sparseInterior fallback) → zoomed ROI click. Local 1344×756 capture scales to 1064×588 (38×21 patches) with 0..1000 rulers and a last-pointer reticle.",
    "hl.c4t": "Balanced-Brace SSE Early-Stop",
    "hl.c4d": "Warm TLS to deepseek-flash (thinking disabled), compact null-free JSON (~25–35 tokens/turn), incremental JSON-close truncation, .none fast structured continuations, and automatic ReasoningEffort.none retry on empty responses.",
    "hl.c5t": "Dual-Layer IME-Immune Input & Speech",
    "hl.c5d": "Single-line text (≤160 UTF-16) dispatches hardware Unicode events (zero clipboard touch, surrogate-pair safe, bypasses CJK IME pre-edit); long/multiline blocks use transient transactional pasteboard restore. Defaults to steady non-full-duplex mode with opt-in experimental duplex.",
    "hl.c6t": "Epistemic Safety Gate & Loop Control",
    "hl.c6d": "Hard-blocks unverified blind clicks on automated watch turns. Single-round requests stop after 1 win/loss; explicit \"watch\": true or the HUD toggle triggers 0 ms AUTO_REARM. Dynamic cycles call resetLoopHistoryForNewObservedCycle() to prevent false LOOP_GUARD trips.",
    "arch.eyebrow": "System Architecture",
    "arch.title": "High-level closed loop and 4-layer pipeline",
    "arch.subtitle": "Pure domain logic (SlimSkydiveCore) stays completely decoupled from macOS runtime services (SlimSkydive).",
    "arch.hlLabel": "High-Level Closed Loop",
    "arch.hlUser": "User",
    "arch.hlUserSub": "Voice / Mouse / Double Esc",
    "arch.hlScreen": "Primary Display",
    "arch.hlPerceive": "Perception & Flow",
    "arch.hlPerceiveSub": "AX + ANE Vision + Tracker",
    "arch.hlBrain": "Memory & VLM",
    "arch.hlBrainSub": "messages[] + SSE JSON",
    "arch.hlSafety": "Safety Gates",
    "arch.hlSafetySub": "Policy + Epistemic + 0ms",
    "arch.hlExec": "Execution & HUD",
    "arch.hlExecSub": "CGEvent + Capsule",
    "arch.hlReturn": "Feedback: Executed actions immediately update the primary display; spoken barge-in or physical mouse movement (>210pt) preempts the gate in 0 ms.",
    "arch.thLayer": "Layer",
    "arch.thMod": "Modules",
    "arch.thRole": "Technical Responsibility",
    "arch.l1": "1. Input & Capture",
    "arch.r1": "macOS 26+ SpeechAnalyzer / VAD with EntityGrounder hotword anchoring; 30 fps ScreenCaptureKit with 32×18 luma diff & 30s CoW ring buffer; synthetic magic-number filter & double-Esc emergency stop.",
    "arch.l2": "2. Perception & Tracking",
    "arch.r2": "Z-Order occlusion culling & 2D CSG click surfaces; ANE hardware-ROI OCR (.sparseInterior fallback); versioned #ID handles; 1064×588 SoM overlay with edge rulers & reticle; 2×2 Lucas-Kanade optical flow & dual-scale tracker.",
    "arch.l3": "3. Memory & Inference",
    "arch.r3": "Genuine multi-turn messages[] with UIElementDelta receipts & AUTO_REARM; dead-action guard & dynamic cycle reset; DeepSeek SSE early-stop plus Codex, OpenAI WS, Claude, Gemini, Ollama, and OpenAI-compatible routing.",
    "arch.l4": "4. Gates & Execution",
    "arch.r4": "Auto routine actions, hard-refused passwords, risky-action confirmation; blind-click hard block on watch turns; atomic preemption; Unicode-first typing & phased trackpad scrolling; click-through Dynamic Capsule & ⌘D inspector.",
    "bench.eyebrow": "Measured Latency",
    "bench.title": "Per-stage timing breakdown",
    "bench.subtitle": "Apple Silicon Mac · 1920×1080 display · 1064×588 SoM upload · DeepSeek V4.1 Flash SSE (thinking disabled).",
    "bench.thStage": "Stage",
    "bench.thRel": "Relative",
    "bench.thTime": "Range",
    "bench.thNote": "Notes",
    "bench.r1": "ASR settle after silence",
    "bench.n1": "Streamed live while speaking",
    "bench.r2": "Snapshot + SoM encode",
    "bench.n2": "CoreGraphics + CoreText + JPEG",
    "bench.r3": "AX + ANE Vision (prewarmed)",
    "bench.n3": "150–270 ms on un-prewarmed continuations",
    "bench.r4": "Model TTFT",
    "bench.n4": "Fast structured continuations (effort: none)",
    "bench.r5": "Streamed JSON generation",
    "bench.n5": "Null-free contract + balanced-brace early-stop",
    "bench.r6": "Safety gate + execution",
    "bench.n6": "Hotkey ~69ms, click ~105–150ms, scroll/type ~140–260ms",
    "bench.rTotal": "End-to-end turn total",
    "bench.nTotal": "Speech end to desktop action completed",
    "bench.d1t": "Model inference speedup",
    "bench.d2t": "End-to-end speedup",
    "bench.d3t": "Canvas / non-AX #IDs",
    "bench.d3s": "Up from 0–1 blind hits",
    "bench.d4t": "Cold release check suite",
    "ui.eyebrow": "Interface & Diagnostics",
    "ui.title": "Product screenshots",
    "ui.subtitle": "Click any image to inspect full resolution.",
    "ui.fig1": "<strong>Figure 1 — Dynamic Capsule (436×40pt).</strong> Collapses to a single top pill during live voice sessions and passes mouse clicks through while acting.",
    "ui.fig2": "<strong>Figure 2 — Floating Control Bar.</strong> Steady non-full-duplex default, explicit experimental duplex toggle, mode selector, and primary-display status.",
    "ui.fig3": "<strong>Figure 3 — Trace &amp; Latency Inspector (⌘D).</strong> Per-stage timing waterfall, SoM input frame preview, prompt log, and raw SSE output.",
    "qs.eyebrow": "Build & Run",
    "qs.title": "Quick start",
    "qs.subtitle": "Requires macOS 14+ (macOS 26+ enables native SpeechAnalyzer) and Swift 6.0+.",
    "qs.c1Title": "Prebuilt Release (v0.9.1)",
    "qs.c2Title": "Build & Verify from Source",
    "qs.copy": "Copy",
    "qs.copied": "Copied",
    "qs.c1Note": "CI artifacts are ad-hoc signed; clear quarantine before first launch.",
    "qs.c2Note": "Supports DeepSeek, Codex, OpenAI WS, Claude, Gemini, Ollama, and OpenAI-compatible APIs.",
    "qs.s1k": "Double-tap Esc",
    "qs.s1": "0 ms emergency stop",
    "qs.s2k": "Mouse move >210pt",
    "qs.s2": "instant manual takeover",
    "qs.s3k": "Password fields",
    "qs.s3": "hard-refused",
    "qs.s4": "toggle HUD / text input"
  },
  zh: {
    "nav.compare": "对比 Skydive",
    "nav.demos": "实拍演示",
    "nav.tech": "核心设计",
    "nav.architecture": "系统架构",
    "nav.benchmarks": "性能实测",
    "nav.quickstart": "编译运行",
    "nav.download": "v0.9.1",
    "hero.badge": "v0.9.1 · macOS 14+ · Swift 6 严格并发 · MIT 协议",
    "hero.title": "不锁死私有模型与封闭视频栈的原生实时桌面协作。",
    "hero.subtitle": "OpenAI Skydive 证明了实时桌控体验成立，但将其锁死在专有模型与封闭 WebRTC 云栈里。SlimSkydive 将混合定位、30 fps 光流追踪、因果记忆与确定性安全全部下沉到原生 Swift 6 客户端 —— 模型无关、亚秒级、全链路白盒可审计。",
    "hero.ctaDemos": "观看 1080p 演示",
    "hero.ctaDownload": "下载 Release (v0.9.1)",
    "hero.ctaSource": "GitHub 源码",
    "cmp.eyebrow": "架构定位",
    "cmp.title": "Skydive vs. SlimSkydive",
    "cmp.subtitle": "客观拆解 Skydive 公开验证了什么、封闭栈受限于什么，以及 SlimSkydive 如何在端侧做出架构级改进与弥补。",
    "cmp.thAxis": "核心维度",
    "cmp.thSky": "OpenAI Skydive（公开资料 / 静态线索）",
    "cmp.thSlim": "SlimSkydive（原生端侧架构）",
    "cmp.a1": "定位范式",
    "cmp.s1": "以连续 H.264 视频流为主、关键帧为辅，重度依赖专有模型（GPT-6.1 Terra）视觉定位。",
    "cmp.o1": "三通道混合定位：AXUIElement（Z-Order 遮挡剔除 + 2D CSG #ID）→ ANE 视觉 OCR → 按需高清 ROI 放大点击。",
    "cmp.a2": "时间与动态",
    "cmp.s2": "云端视频流观察动画与状态过渡，受限于网络 RTT 与采样频率。",
    "cmp.o2": "System 1 / System 2 分层：端侧 30 fps CoW 环缓冲与光流追踪锁定终态后单次唤醒 VLM；认知门禁硬拦截盲猜。",
    "cmp.a3": "记忆与因果",
    "cmp.s3": "依赖闭源有状态云端 Transceiver 维护会话视频上下文与压缩。",
    "cmp.o3": "模型无关 messages[]（仅 N−1 保留缩略图）、不可变动作回执与 UIElementDelta 前后差分。",
    "cmp.a4": "延迟与开放性",
    "cmp.s4": "重建推理栈、原生音频 Token 与 LiveKit WebRTC，绑定单一闭源订阅。",
    "cmp.o4": "语音期并行预热 + 紧凑 SSE + IME 免疫输入：660–930ms，支持 DeepSeek / Codex / Claude / Gemini / Ollama。",
    "cmp.a5": "安全与白盒性",
    "cmp.s5": "云端双层审核与物理接管，内部策略不透明。",
    "cmp.o5": "端侧确定性护栏、CGMainDisplayID 主屏隔离、魔数签名 0ms 双击 Esc 急停、⌘D 全链路 Trace 与 101 项冻结回归检查。",
    "stats.e2e": "端到端单轮延迟",
    "stats.tracking": "光流时序追踪缓冲",
    "stats.vit": "28×28 ViT 对齐上传",
    "stats.checks": "确定性契约回归检查",
    "demos.eyebrow": "实拍演示",
    "demos.title": "未剪辑的真实桌面录屏",
    "demos.subtitle": "四段 1080p 60 fps 带声录屏 —— 覆盖画布连续追踪、网页检索与论文阅读、以及 IDE 实操。",
    "hl.eyebrow": "五个核心架构决策",
    "hl.title": "从第一性原理出发，而非零散补丁",
    "hl.subtitle": "围绕窗口服务、光流追踪、因果记忆与安全门控的系统不变量构建，并明确能力边界。",
    "p.p1t": "零特判（Zero Hacks）",
    "p.p1d": "无硬编码 CSS 选择器、无应用专属点击偏移、无有限语气词枚举集合。",
    "p.p2t": "主屏隔离不变量",
    "p.p2d": "采集与合成输入严格限制在 CGMainDisplayID 主屏内，绝不误触副屏。",
    "p.p3t": "单调冻结核心",
    "p.p3d": "零 AppKit 依赖的 SlimSkydiveCore 由 101 项无 GUI 的 FROZEN-A~X 回归检查守护。",
    "hl.c1t": "30 fps 光流时序追踪",
    "hl.c1d": "30s / 560 变化帧零拷贝 CoW 缓冲与因果水位线（causalEpisodeFloorMs），按 X 分带 2×2 正则化 Lucas-Kanade 光流区分纯纵向抬升与横向/弧线交换，配合清洁静置帧 ±18px 重锚定。",
    "hl.c2t": "真实多轮 messages[] 记忆",
    "hl.c2d": "原生多轮对话仅在 N−1 轮保留 672×378 轻量缩略图（更早帧自动剥图）。读写工具分离并回传不可变语义回执与 UIElementDelta 前后差分，单行框支持 clearFirst 清空重输。",
    "hl.c3t": "三通道 ClickChannel 与 ViT 对齐",
    "hl.c3d": "统一解析 AXUIElement（WindowServer Z-Order 剔除 + 2D CSG 最大净空表面）→ ANE Vision ROI OCR（.sparseInterior 兜底）→ 高清 ROI 放大点击。本地 1344×756 采图缩放对齐至 1064×588（38×21 patch），叠加 0..1000 刻度尺与落点准星。",
    "hl.c4t": "括号平衡 SSE 早停与容错",
    "hl.c4d": "热连接直连 deepseek-flash（关闭 thinking），紧凑无 null JSON（约 25–35 tokens/轮），闭合即截断消除尾部冗余等待；快速续步保持 .none 推理深度，上游偶发空内容时自动以 ReasoningEffort.none 回退重试。",
    "hl.c5t": "双层 IME 免疫输入与稳态语音",
    "hl.c5d": "单行文本（≤160 UTF-16）直发硬件 Unicode 字符流（零剪贴板触碰、不拆代理对、绕过中文拼音预编辑）；长/多行文本走瞬态事务剪贴板安全还原。默认稳态非全双工，支持手动切换实验性全双工。",
    "hl.c6t": "认知安全门禁与循环复位",
    "hl.c6d": "自动观测轮次硬拦截未获追踪确认的盲点误点击；单局任务默认赢/输 1 次即停，显式 \"watch\": true 或开启 HUD 连续模式时触发 0 ms AUTO_REARM；动态周期后调用 resetLoopHistoryForNewObservedCycle() 消除误触 LOOP_GUARD。",
    "arch.eyebrow": "系统架构",
    "arch.title": "高层闭环与 4 层原生管线",
    "arch.subtitle": "纯逻辑核心（SlimSkydiveCore）与 macOS 运行时服务（SlimSkydive）完全解耦。",
    "arch.hlLabel": "高层闭环总览（High-Level）",
    "arch.hlUser": "用户",
    "arch.hlUserSub": "语音 / 键鼠 / 双击 Esc",
    "arch.hlScreen": "Mac 主屏",
    "arch.hlPerceive": "感知与光流追踪",
    "arch.hlPerceiveSub": "AX + ANE 视觉 + 追踪器",
    "arch.hlBrain": "记忆与推理",
    "arch.hlBrainSub": "messages[] + SSE JSON",
    "arch.hlSafety": "安全与认知门控",
    "arch.hlSafetySub": "护栏 + 盲点拦截 + 0ms",
    "arch.hlExec": "执行与 HUD",
    "arch.hlExecSub": "CGEvent + 灵动胶囊",
    "arch.hlReturn": "反馈闭环：动作执行后立即更新主屏状态；开口打断或大幅移鼠（>210pt）在 0 ms 内抢占门控并交还控制权。",
    "arch.thLayer": "层级",
    "arch.thMod": "核心模块",
    "arch.thRole": "技术职责",
    "arch.l1": "1. 输入与采集",
    "arch.r1": "macOS 26+ SpeechAnalyzer / 神经 VAD 与 EntityGrounder 热词锚定；30 fps ScreenCaptureKit（32×18 差分 + 30s CoW 环缓冲）；合成事件魔数过滤与双击 Esc 急停。",
    "arch.l2": "2. 感知与追踪",
    "arch.r2": "Z-Order 遮挡剔除与 2D CSG 表面求解；ANE 硬件 ROI OCR（.sparseInterior 兜底）；版本化 #ID 句柄；1064×588 SoM 标尺与准星；2×2 Lucas-Kanade 光流与双尺度追踪器。",
    "arch.l3": "3. 记忆与推理",
    "arch.r3": "真实多轮 messages[]、UIElementDelta 回执与 AUTO_REARM；死动作禁令与动态周期复位；DeepSeek SSE 早停及 Codex / OpenAI WS / Claude / Gemini / Ollama 多后端路由。",
    "arch.l4": "4. 门控与执行",
    "arch.r4": "常规自动放行、密码硬拒、高危确认；自动观测轮次盲点硬拦截；原子抢占；Unicode 优先输入与手势相位滚轮；执行期穿透灵动胶囊与 ⌘D 调试看板。",
    "bench.eyebrow": "实测延迟",
    "bench.title": "全链路分阶段耗时拆解",
    "bench.subtitle": "Apple Silicon Mac · 1920×1080 主屏 · 1064×588 SoM 上传 · DeepSeek V4.1 Flash SSE（关闭 thinking）。",
    "bench.thStage": "阶段",
    "bench.thRel": "占比参考",
    "bench.thTime": "耗时范围",
    "bench.thNote": "说明",
    "bench.r1": "静音端点 → ASR 收敛",
    "bench.n1": "说话期间实时流式转写",
    "bench.r2": "快照 + SoM 编码",
    "bench.n2": "CoreGraphics + CoreText + JPEG",
    "bench.r3": "AX + ANE 视觉（预热）",
    "bench.n3": "未预热的续步约 150–270 ms",
    "bench.r4": "模型 TTFT",
    "bench.n4": "快速结构化续步（effort: none）",
    "bench.r5": "流式 JSON 生成",
    "bench.n5": "无 null 契约 + 括号平衡早停",
    "bench.r6": "安全门控 + 动作执行",
    "bench.n6": "快捷键 ~69ms，点击 ~105–150ms，滚动/输入 ~140–260ms",
    "bench.rTotal": "端到端单轮总计",
    "bench.nTotal": "说完话到桌面动作完成",
    "bench.d1t": "模型推理提速",
    "bench.d2t": "端到端闭环提速",
    "bench.d3t": "画布 / 无 AX 可用 #ID",
    "bench.d3s": "原基线仅 0–1 个盲猜点",
    "bench.d4t": "CI 冷编译回归套件",
    "ui.eyebrow": "界面与诊断",
    "ui.title": "产品实拍截图",
    "ui.subtitle": "点击任意图片可放大查看原图。",
    "ui.fig1": "<strong>图 1 — 灵动胶囊（436×40pt）。</strong> 实时语音会话下自动收缩为顶部居中单行胶囊，执行动作期间自动开启鼠标穿透。",
    "ui.fig2": "<strong>图 2 — 悬浮控制舱。</strong> 默认稳态非全双工，实验性全双工支持手动切换，清晰呈现协作模式与主屏状态。",
    "ui.fig3": "<strong>图 3 — 全链路耗时与调试看板（⌘D）。</strong> 展示分阶段瀑布耗时、SoM 实拍输入帧、Prompt 与流式 SSE 原始输出。",
    "qs.eyebrow": "编译与运行",
    "qs.title": "快速开始",
    "qs.subtitle": "需要 macOS 14+（macOS 26+ 自动启用原生 SpeechAnalyzer）与 Swift 6.0+。",
    "qs.c1Title": "预编译 Release (v0.9.1)",
    "qs.c2Title": "从源码编译与验证",
    "qs.copy": "复制",
    "qs.copied": "已复制",
    "qs.c1Note": "CI 构建包为开源 Ad-hoc 签名，首次启动前清除隔离属性即可。",
    "qs.c2Note": "支持 DeepSeek、Codex、OpenAI WS、Claude、Gemini、Ollama 与兼容接口。",
    "qs.s1k": "连按两次 Esc",
    "qs.s1": "0 ms 全局急停",
    "qs.s2k": "大幅移鼠 >210pt",
    "qs.s2": "立即手动接管",
    "qs.s3k": "密码输入框",
    "qs.s3": "硬拒绝读取/代填",
    "qs.s4": "切换控制舱 / 文字框"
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
