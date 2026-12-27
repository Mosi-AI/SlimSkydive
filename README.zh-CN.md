<div align="center">

<img src="docs/assets/logo.png" width="96" height="96" alt="SlimSkydive Logo" />

# SlimSkydive

**开源、原生的 macOS 实时桌面协作助手——自由选择你信任的模型。**

[![Platform](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square)](#快速开始)
[![Swift](https://img.shields.io/badge/Swift-6.0-F05138?style=flat-square)](#系统架构)
[![核心自检](https://img.shields.io/badge/核心自检-124%20项通过-10B981?style=flat-square)](#快速开始)
[![在线演示](https://img.shields.io/badge/在线演示-1080p-24DBB8?style=flat-square)](https://mosi-ai.github.io/SlimSkydive/#demos)
[![Release](https://img.shields.io/badge/Release-v0.9.1-2563EB?style=flat-square)](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1)
[![License](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

[English](README.md) · **简体中文**

[观看演示](https://mosi-ai.github.io/SlimSkydive/#demos) · [下载安装包](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1) · [架构思路](#架构思路与取舍) · [系统架构](#系统架构) · [实现参考](ARCHITECTURE.md) · [研究笔记](docs/RESEARCH.md)

</div>

---

SlimSkydive 是一个用 Swift 6 打造的原生 macOS 桌面协作助手。打开会话后，它持续听你说话（支持中英双语）、观察你的主屏幕，以亚秒级的响应与你并肩操作电脑；当你随时开口改口或挪动鼠标时，它会立刻让出控制权。

OpenAI 的 Skydive 让人看到了实时桌面助手的真正潜力：让系统始终准备好处理下一条信息，而不是一问一答地轮流等待。它依靠专有模型、原生音频 Token 和封闭的 WebRTC 管线做到了这一点。SlimSkydive 选择把这份实时性做进一个开放的客户端里——感知、运动追踪、界面定位和安全护栏全部留在 Mac 本机，同时支持原生流式 Tool Calling（GUI + 受限本地工具混合模式）与严格的 `--gui-only` 纯视觉模式，云端模型可以随时在 DeepSeek、Codex、OpenAI、Claude、Gemini 或本地 Ollama 之间切换。

---

## 界面预览

完整的 **6 段未剪辑 1080p 带声实拍录屏**已发布在**[项目官网演示区](https://mosi-ai.github.io/SlimSkydive/#demos)**：

| 演示场景 | 展现的核心能力 | 时长 |
| --- | --- | ---: |
| **三星电子 2020–2026 财报 PPT（跨应用长流程）** | 一镜到底自然中文语音：Chrome 无痕查三星官网 IR 财报 → 本地 WPS 制作 4 页排版规范 PPT（居中封面、4×8 官方数据表、原生柱状图与标题、三段结论），验证跨任务记忆与自绘办公软件精准执行。 | `4:59` |
| **纯英文三仙归洞（Lv 1 → Lv 2）** | 纯英文语音 + 英文灵动岛状态，4/4 零失误满血通关 Lv 1、自动识别过关弹窗切入 Lv 2，并语音即时叫停。 | `1:10` |
| **OSWorld2 · ExpenseFlow 差旅报销核验** | 按页面教程跨 MailHub 邮箱与 ChaseBank 银行对账单核对有效开销，过滤退款与私人消费，填写 3 项明细并匹配 PDF 票据提交（`8/8 PASS`）。 | `1:06` |
| **OSWorld2 · SRE P1 生产故障排查** | 串联故障手册、CloudOps 告警与 TeamChat 实时群聊，推翻早期误判并填写确认根因、回滚版本与精确 `kubectl` 命令关闭工单（`7/7 PASS`）。 | `0:58` |
| **Chrome & arXiv 论文阅读** | 语音发起检索，借助屏幕语境消解口语歧义，多轮连续翻页并阅读 *Attention Is All You Need*。 | `4:11` |
| **VS Code 实时编程协作** | 结合无障碍语义与端侧视觉定位编辑器控件，配合穿透式状态引导与输入法免疫文本输入。 | `1:27` |

<div align="center">

**灵动胶囊** — 语音协作期间自动收缩为可鼠标穿透的极简胶囊条

<img src="docs/assets/dynamic-capsule.png" width="436" alt="SlimSkydive 灵动胶囊" />

<br/><br/>

**悬浮控制舱** — 默认稳态语音，可按需开启全双工实验开关与不同协作模式

<img src="docs/assets/hud-panel.jpg" width="680" alt="SlimSkydive 悬浮控制舱" />

<br/><br/>

**全链路耗时与调试看板（`⌘D`）** — 实时查看分阶段耗时、输入标注帧与模型流式输出

<img src="docs/assets/debug-panel.jpg" width="760" alt="SlimSkydive 全链路调试看板" />

</div>

---

## 与 OpenAI Skydive 的对比

下表对 Skydive 的描述仅基于 OpenAI 公开资料、GPT-6.1 Terra System Card 附录及本机静态线索，考据细节见 [docs/RESEARCH.md](docs/RESEARCH.md)。

| | OpenAI Skydive | SlimSkydive |
| --- | --- | --- |
| **界面定位** | 连续压缩视频流配合专有定位模型。 | 融合遮挡感知的无障碍树几何、带 CPU 自动回退的自愈端侧 OCR、稀疏弹窗与未索引画布文本提升，以及局部放大，覆盖原生应用、自绘办公软件与现代前端页面。 |
| **高速动态** | 在云端视频采样频率与网络往返范围内观察画面变化。 | 本机持续追踪运动变化，画面停稳后再交由模型决策；没看清时主动拦住盲点。 |
| **记忆与因果** | 闭源有状态云端服务管理长会话视频上下文。 | 轻量的双层会话记忆：单步仅保留紧邻上一轮缩略图、动作回执与 UI 差分，同时持久留存跨任务结论并内置 2–8 步周期防循环守卫。 |
| **协议与速度** | 定制推理栈、原生音频 Token 与 LiveKit WebRTC。 | 基于标准 HTTP/2 的原生流式 Tool Calling，把感知与建连藏进说话期，端到端 660–930 ms，模型可热切换。 |
| **安全与掌控** | 云端双层审核与物理输入抢占。 | 本机拒填密码、高危操作必拦确认、严格主屏隔离、可选 `--gui-only` 纯视觉模式、系统级区分物理与合成输入，并开放全链路 Trace。 |

---

## 架构思路与取舍

做桌面助手，真正决定体验上限的往往不在 Prompt 里，而在客户端怎么处理时间、不确定性和控制权。下面几条是 SlimSkydive 最核心的设计判断，也包括我们为此主动接受的边界。

### 观察留在本地，推理只在关键时刻发生

桌面画面以每秒 30 到 60 帧的速度变化，而云端视觉模型的决策频率大约在 0.5 到 1.5 Hz。把所有画面都推上云端，既耗费带宽和延迟，依然容易错过转瞬即逝的动作。SlimSkydive 把这件事拆成两层：连续采集、变化过滤和运动追踪全部留在 Mac 本机完成，云端模型只在你开口下指令、或者动态画面停稳时被唤醒一次。这么做的取舍很明确——它擅长日常桌面协作、回合制操作和“本地盯全程、最后做一次判断”的任务，而不是 60 fps 的高频反射动作游戏。

### 没看清的时候，不让模型猜

多模态模型很少主动承认自己跟丢了。一旦动画糊帧、遮挡或者掉帧，它依然会自信地给出一个看起来挺合理的点击位置。SlimSkydive 把“是否真的看清了过程”和“打算点哪里”分成两个独立判断：如果端侧发现观测连续性不够，就会在执行前拦住这次点击，宁可重新观察，也不盲目出手。这会减少一些侥幸命中的次数，但换来的是真正可靠、可解释的行为。

### 结构化定位优先，再用视觉兜底和纠偏

纯靠像素坐标容易在 Retina 缩放、重叠窗口和小字号上漂移；只靠无障碍树，一遇到画布、游戏、现代事件委托网页或 Qt/GPU 自绘软件就寸步难行。SlimSkydive 把两套能力收拢到同一个目标模型里：无障碍元素结合真实的 WindowServer 窗口遮挡算出最大可点区域；控件稀疏的窗口、自绘下拉弹窗和未索引网页区域并行调用端侧 OCR（内置串行锁与 ANE 冷启动自动 CPU 回退，杜绝静默漏字）并按需提升可点叶文本；太小的目标先放大看清再点击。面对自绘办公与 3D 软件，执行层自动采用双帧悬停稳定点击并支持硬件 `Tab` 逐格填表；同时下一帧截图继续标出上一拍点击的真实落点（`⊕`），模型一眼就能看出偏差并自己修回来。

### 让记忆既连贯持久，又足够轻

单帧无状态调用很容易失忆，在同一个失效按钮上反复打转；反过来，把每一轮完整截图全塞进上下文，不仅会拖慢首字响应，还会让模型混淆“现在”是哪一帧。SlimSkydive 采用双层多轮记忆：画面参照只保留紧邻上一轮的压缩缩略图，同时把已完成任务的「用户目标 → 完整结论」与高频单步操作回执解耦持久化——像“先在浏览器查多年官网财报、再切到本地 WPS 做表格与图表”这类跨应用长流程全程不会忘掉前面查到的数据。只读观察和改变界面的动作彼此分离，每步回传动作回执与结构化 UI 差分，并由 **2–8 步周期防循环守卫**及时拦住网页重定向或弹窗震荡。

### 把关键路径做并行，而不是盲目套 WebRTC

提到“实时助手”，很多人第一反应是上 WebRTC。但如果后端本身是 HTTP/2 图文流式接口，而画面与麦克风音频本来就在同一个本机进程里，硬包一层 RTP 编解码、抖动缓冲和服务端抽帧，只会白白多出一截延迟。SlimSkydive 选择直接压缩眼前的关键路径：趁你还在说话时就提前完成屏幕感知和连接预热，流式输出紧凑计划，说完即可落手。WebRTC 更适合等对接端到端原生音视频模型时再引入——只有那时，UDP 和 Opus 才能真正消掉本地转写跳数和 TCP 队头阻塞。

### 让用户的控制权永远排在第一

只要系统是异步的，就一定会遇到“画面变了但旧计划还在飞”的问题。SlimSkydive 给每一次观测、规划和执行都打上单调递增的代际标记，一旦屏幕变化或用户改口，过期计划在真正碰桌面之前就会被取消。同时，程序发出的合成事件在系统层带着独立标识，绝不会把自己误判成用户操作。密码输入在本地直接拒绝，敏感操作会暂停等待确认，开口喊停、双击 `Esc` 或大幅移动鼠标都能在本地瞬间接管，不需要等云端往返。偶尔因此丢掉一轮快算完的推理，是值得的。

### 用屏幕上下文帮语音消歧

端侧语音识别的优势是隐私和速度，弱点是容易把专业词和短口令听成同音字。SlimSkydive 现已支持**中英双语语音协作与双语灵动胶囊状态**（含完成后完整回复展示与自动收回），会把当前屏幕上的可见文字和识别出的候选发音一并交给意图解析，借界面语境消解歧义。语音交互默认采用稳态轮次，避免话说到一半就抢跑发请求；全双工则作为实验开关留给想尝鲜的人。在跨语种的孤立短指令上，本地识别目前确实不如原生音频模型准确，这也是路线图里重点要补的能力。底层与界面无关的几何计算、遮挡求解、追踪、工具定义、跨任务记忆、安全规则和状态机都收拢在独立的纯 Swift 6 领域模块里，由 **124 项确定的无界面测试**守住，方便长期演进。

---

## 系统架构

### 高层总览

```mermaid
flowchart LR
    User["用户（语音 / 键鼠 / 急停）"]
    Screen["Mac 主屏"]
    S1["端侧感知与追踪"]
    S2["多轮规划（任意 VLM）"]
    Gate["安全、置信度与代际门控"]
    Act["原生执行与视觉反馈"]

    User -->|"自然意图"| S2
    User -->|"0 ms 急停 / 接管"| Gate
    Screen -->|"画面帧 + 语义树"| S1
    S1 -->|"对齐目标 / 停稳事件"| S2
    S2 -->|"动作计划"| Gate
    Gate -->|"放行"| Act
    Act -->|"键鼠 / 滚轮"| Screen
    Act -->|"状态 / 标注"| User
```

### 控制闭环

```mermaid
flowchart TB
    subgraph Input["1. 输入与隔离"]
        Mic["麦克风"] --> Voice["流式 ASR 与屏幕语境消歧"]
        Display["Mac 主屏"] --> Capture["屏流采集与变化门控"]
        Phys["物理键鼠 / 急停"] --> Arbiter["物理与合成输入仲裁"]
    end

    subgraph S1["2. 感知与运动（端侧）"]
        AX["无障碍树与 Z-Order 遮挡"]
        OCR["端侧 OCR 与布局识别"]
        Targets["版本化目标库"]
        Overlay["标注帧与落点回显"]
        Motion["运动与连续性追踪"]
    end

    subgraph S2["3. 规划与记忆（云端或本地模型）"]
        Session["多轮会话、UI 差分与防循环"]
        Router["流式模型路由"]
    end

    subgraph Exec["4. 门控与执行"]
        Policy["端侧安全策略"]
        Epistemic["置信度门控"]
        Fence["代际执行门控"]
        Actuator["输入法免疫原生执行"]
        HUD["胶囊 HUD 与穿透引导层"]
    end

    Display --> AX
    Capture --> OCR
    Capture --> Motion
    AX --> Targets
    OCR --> Targets
    Targets --> Overlay
    Overlay -->|"画面 + 目标"| Session
    Motion -->|"停稳态"| Session
    Voice -->|"转写 + 候选发音"| Session
    Session <-->|"轻量上下文 / 流式计划"| Router
    Session --> Policy
    Session --> Epistemic
    Motion --> Epistemic
    Policy --> Fence
    Epistemic --> Fence
    Voice -->|"本地急停 / 打断"| Fence
    Arbiter -->|"瞬时接管"| Fence
    Fence --> Actuator
    Fence --> HUD
    Actuator -->|"驱动主屏"| Display
```

具体参数、协议格式与各模块职责详见 [ARCHITECTURE.md](ARCHITECTURE.md)。

---

## 性能表现

在 **Apple Silicon Mac** 上搭配默认 **DeepSeek V4.1 Flash** SSE 接口（`thinking: disabled`）的典型实测表现：

| 阶段 | 典型耗时 | 说明 |
|---|---:|---|
| 语音停顿 → 最终转写收敛 | `24 – 67 ms` | 说话期间同步流式转写 |
| 屏幕感知（无障碍树 + OCR） | **`0 ms` 额外等待** | 与说话过程并行预热 |
| 模型首字延迟与流式规划 | `470 – 675 ms` | 预热长连接，紧凑输出早停 |
| 本地安全门控与桌面执行 | `69 – 260 ms` | 点击、快捷键、滚动及输入法免疫文本输入 |
| **端到端（说完话 → 动作完成）** | **`660 – 930 ms`** | 亚秒级交互闭环 |

在几乎没有无障碍语义信息的画布或自绘界面上，混合感知通常能直接提取出 **20–65 个以上**可点击目标。

---

## 快速开始

### 直接下载

前往 [GitHub Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1) 获取最新的 `.dmg` 或 `.zip` 安装包：

```bash
# CI 构建采用 Ad-hoc 签名，首次启动前清除隔离属性即可
xattr -cr /Applications/SlimSkydive.app
open /Applications/SlimSkydive.app --args --debug
```

### 从源码编译

需要 **macOS 14.0+**（推荐 Apple Silicon；macOS 26+ 支持原生 `SpeechAnalyzer`）以及 **Swift 6.0+**。

```bash
git clone https://github.com/Mosi-AI/SlimSkydive.git
cd SlimSkydive

# 运行 124 项无界面架构与不变量检查
swift run -c release SlimSkydiveChecks

# 编译、签名并校验 dist/SlimSkydive.app
./scripts/build-app.sh

# 运行生命周期与感知自检
./dist/SlimSkydive.app/Contents/MacOS/SlimSkydive --self-test

# 可选：以纯 GUI 模式启动（禁用本地文件/命令工具）
open ./dist/SlimSkydive.app --args --gui-only --debug
```

本地频繁重编时，可通过 `SIGN_IDENTITY="<证书名>" ./scripts/build-app.sh` 指定自签名证书，保留屏幕录制与辅助功能授权。

### 配置模型

在**设置（`⌘,`）**中填入 API Key（加密保存于 macOS 钥匙串），或通过环境变量 / `~/.env` 提供；密钥不会写入任何日志或 Trace。

| 供应商 | 模型 | 鉴权 | 说明 |
|---|---|---|---|
| **DeepSeek** *（默认）* | `deepseek-flash` | `DEEPSEEK_API_KEY` | 低延迟 SSE（`thinking: disabled`） |
| **Codex** | `gpt-6.1-terra` | 本地守护进程 | 复用持久 `codex app-server` |
| **OpenAI** | `gpt-6.1-terra` | `OPENAI_API_KEY` | 持久 Responses WebSocket |
| **Anthropic Claude** | `claude-sonnet-4-5` | `ANTHROPIC_API_KEY` | 标准 Messages API |
| **Google Gemini** | `gemini-2.5-flash` | `GEMINI_API_KEY` | 标准 Gemini API |
| **OpenAI 兼容接口** | `openai/gpt-4.1` | `OPENAI_COMPATIBLE_API_KEY` | OpenRouter / Qwen / vLLM 等 |
| **Ollama（本地）** | `qwen3-vl:8b` | 无需 Key | 离线本地视觉推理 |

### 权限与常用控制

首次运行请在设置（`⌘,`）授予**屏幕录制**与**辅助功能**权限；如需语音协作，同时开启**麦克风**与**语音识别**。

- **协作模式**：**实时协作**（常规操作直接执行，密码框自动拒绝，支付/删除/外发与高危命令暂停等待确认）、**逐次确认**，以及**仅视觉引导**（只在屏幕上画提示，不注入任何键鼠输入）。
- **快捷键**：`⌃⌥ Space` 唤出或隐藏控制舱；连按两次 `Esc` / `⌃⌥ .` 或直接说 *“停 / 别动 / 取消”* 可立即终止；大幅移动鼠标可随时接管；`⌘D` 打开调试看板。

---

## 仓库结构

```text
SlimSkydive/
├── Sources/SlimSkydiveCore/     # 零 UI 领域核心（几何、定位、工具契约、流式 JSON、追踪、安全、记忆与状态）
├── Sources/SlimSkydive/         # macOS 运行时（主屏隔离、采集、AX + 自愈 OCR、语音、路由、本地工具、执行与 HUD）
├── Sources/SlimSkydiveChecks/   # 124 项确定的无界面检查
├── docs/RESEARCH.md             # Skydive 与同类开源项目的一手研究笔记
├── site/                        # 双语项目官网与未剪辑演示视频
└── ARCHITECTURE.md              # 详细技术实现参考
```

---

## 后续方向

- **原生 WebRTC Realtime 接入**：面向端到端原生音视频模型开放 RTP 与 DataChannel 通道，复用现有的定位和执行底座。
- **可扩展的本地控制策略**：把端侧连续观测进一步延伸到更低延迟的本地反射控制环。
- **更准的中文短口令识别**：评估短句听写与可选的本地/云端中文语音后端。
- **可选跨应用语义桥**：在统一目标模型下按需接入浏览器与 Electron 的语义通道。

---

## 开源协议

基于 [MIT License](LICENSE) 开源。
