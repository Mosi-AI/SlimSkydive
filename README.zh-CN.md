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
| **界面定位** | 连续压缩视频流配合专有定位模型。 | 遮挡感知的无障碍树、端侧 OCR 与局部放大统一为一套编号目标模型，覆盖原生应用、自绘软件与网页画布。 |
| **高速动态** | 在云端视频采样频率与网络往返范围内观察画面变化。 | 端侧 30 fps 持续追踪动态，画面停稳后再交由模型决策；没看清时主动拦住盲点。 |
| **记忆与因果** | 闭源有状态云端服务管理长会话视频上下文。 | 双层因果记忆：单步保持轻量工作上下文（N−1 缩略图、回执、UI 差分），同时持久留存跨任务结论，支撑多应用长流程。 |
| **执行与速度** | 定制推理栈、原生音频 Token 与 LiveKit WebRTC。 | 基于标准 HTTP/2 的原生流式工具调用（支持混合或纯 GUI 模式），端到端 660–930 ms，模型可热切换。 |
| **安全与掌控** | 云端双层审核与物理输入抢占。 | 严格主屏隔离、本机凭据拒填、高危操作必拦确认、0 ms 物理接管，并开放全链路 Trace。 |

---

## 架构思路与取舍

做桌面助手，真正决定体验上限的往往不在 Prompt 里，而在客户端的架构设计。SlimSkydive 由六条核心设计原则支撑：

### 1. 观察留在本地，推理按需唤醒

桌面画面以每秒 30 到 60 帧变化，而云端视觉模型的决策频率约在 0.5 到 1.5 Hz。把所有画面都推上云端既耗带宽又添延迟，仍会错过转瞬即逝的变化。SlimSkydive 将闭环拆成两层：采集、变化检测与运动追踪全部留在 Mac 本机持续运行，云端模型只在你开口、动态停稳或界面切屏时唤醒一次——专为日常桌面协作、多步业务流和连续视觉判断打造，而非 60 fps 的高频反射动作游戏。

### 2. 结构化定位优先，视觉兜底与纠偏

纯靠像素坐标容易在缩放、重叠窗口和小字号上漂移；只靠无障碍树，一遇到画布、游戏或自绘软件就寸步难行。SlimSkydive 把两者统一到同一套编号目标模型（`#ID`）之下：无障碍元素结合真实 WindowServer 遮挡算出最大可点区域，遇到稀疏或自绘界面时由端侧 OCR 与视觉定位无缝补位，太小的目标先放大再点。下一帧还会标出上一拍点击的真实落点（`⊕`），让模型一眼看出偏差并自己修回来。

### 3. GUI 操控与本地工具统一编排

与在聊天框外拼凑脆弱脚本不同，SlimSkydive 让桌面键鼠操控与受限本地文件/命令工具（`read_file`、`write_file`、`edit_file`、`run_command`）共享同一套类型化工具契约、同一个流式工具调用循环和同一套安全护栏。需要严格纯视觉 GUI 自动化时，只需加上 `--gui-only` 即可只保留界面操作能力。

### 4. 工作记忆与会话记忆分层

跨应用长流程最容易栽在两个极端：堆叠历史截图会拖慢每一轮响应，而高频操作记录又会把早期调研结果挤出上下文。SlimSkydive 将记忆分成两层：**工作记忆**只保留紧邻上一帧的压缩缩略图、工具回执和 UI 前后差分；**会话记忆**则跨阶段持久留存已完成子任务的核验结论。配合内置循环检测，系统能及时跳出死胡同。

### 5. 没看清的时候，绝不让模型猜

多模态模型很少主动承认自己跟丢了。一旦动画糊帧、遮挡或者掉帧，它依然会自信地给出一个看似合理的坐标。SlimSkydive 把“是否看清了过程”与“打算点哪里”拆成独立判断：只要端侧观测连续性不够，就会在执行前直接拦住点击、重新观察，换来可靠且可解释的行为。

### 6. 让人的控制权永远排在最前

单调递增的代际标记会在画面变化或用户改口时立刻作废过期计划；系统层将物理键鼠与合成事件独立标识，确保助手绝不误打断自己，而开口喊停、双击 `Esc` 或大幅移鼠都能在本地 **0 ms 接管**。严格主屏隔离（跨屏应用自动归位至主屏，不打扰副屏全屏窗口）、中英双语屏幕语境语音、本机凭据拒填与高危确认，全部建立在零 UI 依赖的 Swift 6 领域核心之上，由 **124 项确定的无界面检查**守住。

---

## 系统架构

### 高层总览

```mermaid
flowchart LR
    User["用户（双语语音 / 键鼠 / 急停）"]
    Screen["Mac 主屏"]
    S1["端侧感知与 30 fps 追踪"]
    S2["双层记忆与工具调用规划（任意 VLM）"]
    Gate["安全、置信、防循环与代际门控"]
    Act["GUI + 本地工具与灵动胶囊 HUD"]

    User -->|"自然意图"| S2
    User -->|"0 ms 急停 / 接管"| Gate
    Screen -->|"画面帧 + 语义树"| S1
    S1 -->|"统一 #ID 目标 / 停稳态"| S2
    S2 -->|"流式工具调用"| Gate
    Gate -->|"放行"| Act
    Act -->|"键鼠 / 本地工具"| Screen
    Act -->|"双语状态 / 引导"| User
```

### 控制闭环

```mermaid
flowchart TB
    subgraph Input["1. 输入与主屏隔离"]
        Mic["麦克风"] --> Voice["中英双语流式 ASR 与屏幕消歧"]
        Display["Mac 主屏"] --> Capture["屏流采集与主屏工作区守护"]
        Phys["物理键鼠 / 急停"] --> Arbiter["物理与合成输入仲裁"]
    end

    subgraph S1["2. 统一感知与运动（端侧）"]
        AX["无障碍树与 Z-Order 遮挡"]
        OCR["端侧 OCR 与视觉目标补全"]
        Targets["版本化 #ID 目标库"]
        Overlay["标注帧与落点回显（⊕）"]
        Motion["30 fps 运动与连续性追踪"]
    end

    subgraph S2["3. 记忆与工具调用规划（云端或本地模型）"]
        Session["双层记忆（跨任务结论 + N−1 单步 + UI 差分）"]
        Router["流式工具调用路由（混合 / --gui-only）"]
    end

    subgraph Exec["4. 确定性门控与执行"]
        Policy["端侧安全策略与防循环"]
        Epistemic["置信度门控"]
        Fence["代际执行水位线"]
        Actuator["输入法免疫 GUI + 受限本地工具"]
        HUD["双语灵动胶囊与 ⌘D 调试看板"]
    end

    Display --> AX
    Capture --> OCR
    Capture --> Motion
    AX --> Targets
    OCR --> Targets
    Targets --> Overlay
    Overlay -->|"画面 + #ID 目标"| Session
    Motion -->|"停稳态"| Session
    Voice -->|"转写 + 屏幕语境"| Session
    Session <-->|"双层上下文 / 流式工具调用"| Router
    Session --> Policy
    Session --> Epistemic
    Motion --> Epistemic
    Policy --> Fence
    Epistemic --> Fence
    Voice -->|"0 ms 本地急停"| Fence
    Arbiter -->|"0 ms 手动接管"| Fence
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
| 模型首字延迟与流式工具调用 | `470 – 675 ms` | 预热长连接，紧凑输出 |
| 本地门控与桌面执行 | `69 – 260 ms` | 点击、快捷键、滚动及输入法免疫文本输入 |
| **端到端（说完话 → 动作完成）** | **`660 – 930 ms`** | 亚秒级交互闭环 |

**为什么先用 HTTP/2 流式而不是盲目套 WebRTC？** 当画面与麦克风音频本来就在同一本机进程内存里、模型也提供标准 HTTP/2 图文流式接口时，硬包一层 RTP 编解码和抖动缓冲只会平白增加延迟。SlimSkydive 选择趁说话期并行预热感知与长连接，把 WebRTC 留给未来的端到端原生音视频模型。在几乎没有无障碍语义的画布或自绘界面上，统一感知通常能直接提取出 **20–65 个以上**可点击目标。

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
