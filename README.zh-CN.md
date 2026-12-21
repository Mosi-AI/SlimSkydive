<div align="center">

<img src="docs/assets/logo.png" width="96" height="96" alt="SlimSkydive Logo" />

# SlimSkydive

**不锁死私有模型与封闭视频栈的 macOS 原生实时桌面协作助手**

Swift 6 严格并发 · System 1 / System 2 分层 · 模型无关 · 端侧确定性安全

[![Platform](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square)](#快速开始)
[![Swift](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?style=flat-square)](#系统架构)
[![官网](https://img.shields.io/badge/项目官网-在线演示视频-24DBB8?style=flat-square)](https://mosi-ai.github.io/SlimSkydive/)
[![Release](https://img.shields.io/badge/Release-v0.9.1-2563EB?style=flat-square)](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1)
[![Latency](https://img.shields.io/badge/端到端延迟-660--930ms-10B981?style=flat-square)](#性能实测)
[![Checks](https://img.shields.io/badge/SlimSkydiveChecks-101%20Passed-059669?style=flat-square)](#2-从源码编译与验证)
[![License](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

[English](README.md) · **简体中文**

[官网与视频演示](https://mosi-ai.github.io/SlimSkydive/#demos) · [下载 Release](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1) · [对比 Skydive](#与-openai-skydive-的架构对比) · [架构文档](ARCHITECTURE.md) · [技术调研](docs/RESEARCH.md)

</div>

---

OpenAI **Skydive** 证明了一件事：实时桌面助手的体验质变，来自**让系统始终准备好处理下一条信息**。但它的实现建立在专有模型（`GPT-6.1 Terra`）、原生音频 Token 与封闭 WebRTC 视频栈之上，外部开发者无法复刻、审计或自由替换模型。

**SlimSkydive 走的是另一条路。** 它不是在回合制截图上打补丁，也不是盲目套壳 WebRTC，而是将**混合定位、30 fps 时序追踪、因果记忆与确定性安全门**全部下沉到纯原生 **Swift 6** 客户端——不依赖专有 GUI 模型，也能对接 DeepSeek、Codex、OpenAI、Claude、Gemini 或本地 Ollama，跑出 **660–930ms** 的亚秒级实时闭环。

> **口径与边界说明**：下文对 OpenAI Skydive 的描述严格基于公开博客、GPT-6.1 Terra System Card 附录与本机静态线索（详见 [docs/RESEARCH.md](docs/RESEARCH.md)），不对闭源服务端内部耗时做无依据猜测。同时，云端 VLM 决策频率约 `0.5–1.5 Hz`，适合桌面协同、离散/回合制操作与「本地 30 fps 追踪 + 单次决策」场景；若无本地低延迟控制策略，**不适用于 60 fps 动作/跑酷等高频反射类游戏**。

---

## 与 OpenAI Skydive 的架构对比

| 核心维度 | OpenAI Skydive（公开资料 / 静态线索） | 局限与前提 | SlimSkydive 的架构级改进与弥补 |
| --- | --- | --- | --- |
| **定位范式**<br/>如何点得准 | 以连续 H.264 视频流为主、关键帧为辅，重度依赖专有模型（`GPT-6.1 Terra`）的端到端视觉定位。 | 通用 VLM 直接看压缩视频时，面对小字号、无标签图标、遮挡控件与自绘界面容易点偏。 | **三通道混合定位**：原生/Web/IDE 走 `AXUIElement`（WindowServer Z-Order 遮挡剔除 + 2D CSG 最大净空 `#ID` 句柄）；稀疏/画布界面并行调用 ANE `Vision` OCR；极小目标自动触发高清 ROI `zoom` 放大再点。 |
| **时间与动态**<br/>高速变化怎么办 | 云端接收视频流理解动画与加载状态，受限于采样频率与网络往返 RTT。 | 毫秒级交叉交换、瞬闪结束的画面容易被云端漏掉，且模型没看清时倾向于盲猜。 | **System 1 / System 2 分层**：端侧 `ScreenCaptureKit` 维护 30 fps / 30s 零拷贝 CoW 环缓冲，运行 Lucas-Kanade 光流与双向校验追踪锁定终态，仅在停稳后唤醒云端一次；**`TemporalEpistemicGate`** 在置信度不足时硬拦截盲猜点击。 |
| **记忆与因果**<br/>如何维持连续性 | 依赖闭源有状态云端 Transceiver 维护长会话视频上下文与压缩。 | 通用无状态 API 要么每轮失忆，要么堆砌历史截图拖爆 Token 与 TTFT，且无法确认动作是否生效。 | **模型无关的轻量因果记忆**：维护真实多轮 `messages[]`（仅 `N−1` 轮保留 `672×378` 轻量缩略图，更早自动剥图），读写工具分离并回传不可变动作回执与 `UIElementDelta` 前后差分。 |
| **延迟与开放性**<br/>如何不锁单一厂商 | 重建推理栈、原生音频 Token 与 LiveKit WebRTC（`WARP` 握手优化），相对旧版 CUA 提速 17×–26×。 | 绑定单一闭源订阅与 macOS 26+ 管线；换用第三方或本地模型通常退回 5–15s/步。 | **关键路径前置并行**：语音期预热 AX、ANE Vision 与 TLS（说完 `0ms` 额外感知等待）；紧凑无 `null` 流式早停 + IME 免疫原生输入，在标准协议上实现 **`660–930ms` 端到端**，支持多云与本地模型热切换。 |
| **安全与白盒性**<br/>出错如何兜底 | 云端双层实时审核、高危操作确认与物理输入抢占（策略不透明）。 | 黑盒护栏外部不可审计；多屏误触、合成事件自激与延迟回退难以定位。 | **端侧确定性护栏 + 全链路白盒**：密码框硬拒与高危必拦全在本地执行；`CGMainDisplayID` 主屏硬隔离；魔数签名区分物理/合成输入（双击 `Esc` `0ms` 急停）；内置 `⌘D` 分阶段 Trace 与 **101 项无 GUI 冻结回归检查**。 |

---

## 界面预览

> **观看完整 4 段未剪辑 1080p 60 fps 演示录屏**（三仙归洞 Lv 1 / Lv 2、Chrome 与 arXiv 论文、VS Code 实时编程）请前往 **[项目官网演示区](https://mosi-ai.github.io/SlimSkydive/#demos)**。

<div align="center">

**灵动胶囊（Dynamic Capsule）** — 实时语音会话自动收缩为 `436×40pt` 单行胶囊（执行期鼠标穿透）

<img src="docs/assets/dynamic-capsule.png" width="436" alt="SlimSkydive 灵动胶囊" />

<br/><br/>

**悬浮控制舱** — 默认稳态非全双工，实验性全双工支持手动切换，一键选择协作模式与观测开关

<img src="docs/assets/hud-panel.jpg" width="680" alt="SlimSkydive 悬浮控制舱" />

<br/><br/>

**全链路耗时与调试看板（`⌘D`）** — 分阶段瀑布耗时、SoM 实拍输入帧与流式模型原始返回监控

<img src="docs/assets/debug-panel.jpg" width="760" alt="SlimSkydive 全链路调试看板" />

</div>

---

## 五个核心架构决策

项目不再罗列零散补丁，而是收敛为五条正交的系统不变量（完整实现细节见 [ARCHITECTURE.md](ARCHITECTURE.md)）：

1. **System 1 端侧观测 / System 2 云端推理**：连续动态全部在本地 30 fps 消化（`PrimaryScreenStream` + `TemporalObserver` + `TemporalEpistemicGate`），云端 VLM 只在关键事件停稳或用户发声时决策。
2. **统一 `0..1000` 混合感知空间**：原生 AX 树、WindowServer Z-Order、ANE Vision OCR 与高清 ROI 放大图共享同一归一化坐标系，云端帧对齐 `28×28` ViT Patch（`1064×588` = `38×21` patch，节省约 33% 视觉 Token 且无补零浪费）。
3. **无截图膨胀的因果多轮记忆**：以真实 `messages[]`（仅 `N−1` 保留缩略图）+ 读写分离回执 + `UIElementDelta` 差分传递状态变化，取代无状态 Prompt 补丁。
4. **标准协议上的零等待关键路径**：感知与 TLS 预热藏进说话期，紧凑协议流式闭合即早停；在 HTTP/2 SSE 图文模型前刻意不套壳 WebRTC，避免多出 `50–120ms` 负优化延迟。
5. **确定性控制权与单调冻结核心**：`SafetyPolicy`、`CGMainDisplayID` 主屏钳制与魔数输入仲裁保证人类始终拥有最高控制权；零 AppKit 依赖的 `SlimSkydiveCore` 由 **101 项只增不减的回归契约（`FROZEN-A ~ FROZEN-X`）** 守护。

---

## 系统架构

### 高层架构总览（High-Level）

```mermaid
flowchart LR
    User["用户 (语音 / 键鼠 / 双击 Esc)"]
    Screen["Mac 主屏 (CGMainDisplayID)"]
    Perceive["System 1: 混合感知与 30fps 光流"]
    Agent["System 2: 因果记忆与任意 VLM"]
    Safety["确定性安全与认知门控"]
    Act["原生执行与 HUD 反馈"]

    User -->|"自然语音指令"| Agent
    User -->|"0ms 急停 / 打断 / 接管"| Safety
    Screen -->|"30fps 画面 + AX 树"| Perceive
    Perceive -->|"SoM 帧 / #ID / 终态轨迹"| Agent
    Agent -->|"动作计划"| Safety
    Safety -->|"放行"| Act
    Act -->|"键鼠 / 滚轮"| Screen
    Act -->|"状态 / 引导标注"| User
```

### 详细模块数据流与控制闭环（Detailed）

```mermaid
flowchart TB
    subgraph Input["1. 输入与实时采集"]
        Mic["AVAudioEngine 持续拾音"] --> Voice["VoiceStream (SpeechAnalyzer / 实词打断 / EntityGrounder)"]
        Display["Mac 主屏 (CGMainDisplayID)"] --> SCK["PrimaryScreenStream (30fps / 32x18 差分 / 30s CoW 环缓冲)"]
        Phys["物理键鼠 / 双击 Esc"] --> Arbiter["InputArbiter (过滤合成魔数事件)"]
    end

    subgraph Perception["2. 混合感知与时序引擎 (System 1)"]
        AX["AXInspector (Z-Order 遮挡剔除 / 2D CSG)"]
        Vision["VisionPerception (ANE ROI / .sparseInterior OCR)"]
        Cache["WorldStateCache + ClickChannel (版本化 #ID 句柄)"]
        SoM["SoMAnnotator (1064x588 / #ID / 刻度尺 / 准星)"]
        Temporal["TemporalObserver (2x2 Lucas-Kanade 光流 / 双尺度追踪)"]
    end

    subgraph Brain["3. 编排、记忆与推理 (System 2)"]
        Session["SessionController (messages[] / UIElementDelta / AUTO_REARM)"]
        SM["TurnStateMachine (死动作 / LOOP_GUARD / 周期复位)"]
        Router["ModelRouter (DeepSeek SSE / Codex / OpenAI WS / Claude / Gemini / Ollama)"]
    end

    subgraph Exec["4. 安全门控与桌面执行"]
        Policy["SafetyPolicy (常规放行 / 密码硬拒 / 高危必拦)"]
        Epistemic["TemporalEpistemicGate (盲点误点硬拦截)"]
        Gate["ActionGate (原子执行与抢占门控)"]
        Actuator["DesktopActuator (CGEvent / IME 免疫输入 / 手势滚轮)"]
        HUD["灵动胶囊 HUD + CanopyOverlay (执行期穿透)"]
        Debug["DebugPanelView (Cmd+D 全链路 Trace)"]
    end

    Display --> AX
    SCK --> Vision
    SCK --> Temporal
    AX --> Cache
    Vision --> Cache
    Cache --> SoM
    SoM -->|"当前帧 + 控件表"| Session
    Temporal -->|"因果水位线 / 终态轨迹"| Session
    Voice -->|"ASR 文本 / 跨模态纠偏"| Session
    Session <--> SM
    Session <-->|"1064x588 单帧 + N-1 缩略图 / 流式 SSE"| Router
    Session --> Policy
    Session --> Epistemic
    Temporal --> Epistemic
    Policy --> Gate
    Epistemic --> Gate
    Voice -->|"阶段1 Freeze / 急停词"| Gate
    Arbiter -->|"0ms 急停 / 接管让权"| Gate
    Gate --> Actuator
    Gate --> HUD
    Actuator -->|"驱动主屏动作"| Display
    Session --> Debug
```

### 仓库目录结构

```text
SlimSkydive/
├── .github/workflows/             # macOS arm64 Release CI 与 GitHub Pages 部署
├── Package.swift                  # Swift 6.0 包定义 (SlimSkydiveCore / SlimSkydive / SlimSkydiveChecks)
├── ARCHITECTURE.md                # 系统架构与实时控制链路详述
├── Resources/Info.plist           # 应用包配置与 macOS TCC 权限说明
├── Sources/
│   ├── SlimSkydiveCore/           # 零 AppKit 核心域：几何、2D CSG、ClickChannel、时序追踪、安全策略与状态机
│   ├── SlimSkydive/               # macOS 原生宿主：采集、缓存、AX/Vision、光流观测、语音、路由、执行、HUD 与调试
│   └── SlimSkydiveChecks/         # 101 项无 GUI 确定性回归检查（FROZEN-A ~ FROZEN-X）
├── docs/
│   ├── RESEARCH.md                # OpenAI Skydive 一手考证与开源同类项目横评
│   └── assets/                    # 应用图标 (logo.png) 与界面预览截图
├── site/                          # 极简双语项目官网与 1080p 60 fps 实拍视频
└── scripts/                       # build-app.sh 编译签名打包 & icon.swift 矢量图标生成
```

---

## 性能实测

测试环境：**Apple Silicon Mac**（主屏 `1920×1080`，本地采集 `1344×756`，云端编码 `1064×588`，默认 **DeepSeek V4.1 Flash SSE**、`thinking: disabled`）：

| 链路阶段 | 实测耗时 | 说明 |
|---|---:|---|
| 语音静音端点 → 最终 ASR 收敛 | `24 – 67 ms` | 说话期间实时流式转写 |
| 快照 + SoM / 刻度尺 / 准星编码 | `5 – 15 ms` | CoreGraphics + CoreText + JPEG |
| AX + ANE Vision（语音期预热） | **`0 ms` 额外等待** | 未预热续步约 `150 – 270 ms` |
| 模型首字延迟（TTFT） | `220 – 573 ms` | 快速结构化续步实测（常规热连接 `~272–515 ms`） |
| 流式 JSON 生成 | `95 – 175 ms` | 紧凑无 `null` 协议 + 括号平衡早停 |
| 模型推理总计 | **`470 – 675 ms`** | TTFT + 流式生成 |
| 安全门控 + 桌面动作执行 | `69 – 260 ms` | 按键 `~69ms`、点击 `~105–150ms`、滚动/输入 `~140–260ms` |
| **端到端（说完话 → 动作完成）** | **`660 – 930 ms`** | **稳定进入亚秒级实时闭环** |

| 指标 | 初版基线（冷进程 + 双图 + 冗余 Schema） | 当前架构（`v0.9.x`） | 提升 |
|---|---:|---:|---|
| 模型推理总耗时 | `~5,800 – 6,500 ms` | **`470 – 675 ms`** | **~10× 更快** |
| 端到端单轮耗时 | `~6,800+ ms` | **`660 – 930 ms`** | **~8× 更快** |
| 自绘/无 AX 窗口可用 `#ID` | `0 – 1` | **`20 – 65+`** | 零偏移命中 |
| 高速动态追踪与防误点 | 不支持 | **30 fps CoW + 光流 + 认知门禁** | 多局闭环通过 |

---

## 快速开始

### 1. 直接下载预编译安装包

前往 [GitHub Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.1) 下载 `.dmg` 或 `.zip`：

```bash
# CI 包为开源 Ad-hoc 签名，首次启动前清除隔离属性即可
xattr -cr /Applications/SlimSkydive.app
open /Applications/SlimSkydive.app --args --debug
```

### 2. 从源码编译与验证

环境要求：**macOS 14.0+**（Apple Silicon 推荐；macOS 26+ 自动启用原生 `SpeechAnalyzer` / `SpeechDetector`）与 **Swift 6.0+**。

```bash
git clone https://github.com/Mosi-AI/SlimSkydive.git
cd SlimSkydive

# 运行全部 101 项架构与 FROZEN-A..X 回归检查（release 模式冷编约 31s）
swift run -c release SlimSkydiveChecks

# 编译、打包图标、签名并校验 dist/SlimSkydive.app
./scripts/build-app.sh

# 运行端到端生命周期 + Vision/SoM 自检
./dist/SlimSkydive.app/Contents/MacOS/SlimSkydive --self-test
```

> **本地高频调试提示**：在「钥匙串访问」创建自签名代码签名证书（如 `OpenSkydive Local Dev`），之后使用 `SIGN_IDENTITY="OpenSkydive Local Dev" ./scripts/build-app.sh`，重打包可持久保留屏幕录制与辅助功能 TCC 授权。

### 3. 配置模型供应商

在应用设置（`⌘,`）保存至系统钥匙串（推荐），或通过环境变量 / `~/.env` 自动加载（日志与转储绝不泄露密钥）：

| 供应商 | 推荐模型 | 环境变量 (`~/.env`) | 默认端点 / 说明 |
|---|---|---|---|
| **DeepSeek (V4.1 Flash)** *(默认)* | `deepseek-flash` | `DEEPSEEK_API_KEY` | `https://api.deepseek.com`（`thinking: disabled` SSE） |
| **Codex 账户（持久会话）** | `gpt-6.1-terra` | 无需 Key | 复用本机 `codex app-server` |
| **OpenAI API (Responses WS)** | `gpt-6.1-terra` | `OPENAI_API_KEY` | `https://api.openai.com/v1`（持久 WebSocket） |
| **Anthropic Claude** | `claude-sonnet-4-5` | `ANTHROPIC_API_KEY` | `https://api.anthropic.com/v1` |
| **Google Gemini** | `gemini-2.5-flash` | `GEMINI_API_KEY` | `https://generativelanguage.googleapis.com/v1beta` |
| **OpenAI 兼容接口** | `openai/gpt-4.1` | `OPENAI_COMPATIBLE_API_KEY` | OpenRouter / Qwen / vLLM 等 |
| **Ollama 本地模型** | `qwen3-vl:8b` | 无需 Key | `http://127.0.0.1:11434`（离线本地视觉） |

### 4. 首次运行权限

打开设置页（`⌘,`）授予：**屏幕录制**、**辅助功能**，以及实时语音协作所需的 **麦克风** 与 **语音识别** 权限。

---

## 交互模式与安全护栏

- **三种协作模式**：**实时协作**（默认，常规自动执行、密码框硬拒、支付/删除/外发/高危命令琥珀框必拦）、**逐次确认**（每步高亮预览等待确认）、**仅视觉引导**（仅通过 `CanopyOverlay` 画框/箭头不注入键鼠）。
- **默认稳态语音**：默认运行非全双工模式消除无效投机请求与断句串扰；实验性全双工支持在设置中手动切换。

| 快捷键 / 语音 | 功能说明 |
|---|---|
| `⌃⌥ Space` | 唤出/隐藏悬浮舱，或在胶囊态下展开文字输入框 |
| **连按两次 `Esc`** / `⌃⌥ .` | 最高优先级 `0ms` 全局急停并清空屏幕标注 |
| 单按 `Esc` | 清除引导标注，或取消当前待确认的高危动作 |
| 语音 **“停 / 别动 / 取消 / Stop”** | 本地 `0ms` 急停（不经过云端往返） |
| 语音 **“确认 / 允许 / 继续 / Yes”** | 放行高危拦截步骤 |
| **大幅移动物理鼠标（`>210pt`）** | 物理接管并立即中止当前自动化轮次 |
| `⌘D`（激活窗口时）或点击 `🐞` | 打开实时全链路调试面板（`~/.slimskydive/latest-debug-trace.md`，`0600`） |

---

## WebRTC 边界与演进路线

- **何时不该上 WebRTC**：对 `deepseek-flash` / Claude / Qwen-VL 这类 HTTP/2 SSE 图文模型，本地采帧与音频本就在同一进程内存；强行套壳 WebRTC（编解码 + Jitter Buffer + 抽帧网关）只会引入 `50–120 ms` 负优化延迟。
- **何时值得引入 WebRTC**：当后端原生暴露实时音视频流与服务端语义 VAD（如 OpenAI Realtime / GPT-Live）时，Opus RTP/UDP + SCTP DataChannel 可直接消灭本地 ASR 同音损耗与弱网队头阻塞。

**Roadmap**
- [ ] **可选原生 WebRTC Realtime Provider**：接入音频轨 + DataChannel 工具通道，复用现有 Set-of-Mark 与 `WorldStateCache` 底座。
- [ ] **可扩展的本地 System 1 反射策略**：将端侧 30 fps 实时观测进一步扩展为可插拔的低延迟本地控制环。
- [ ] **中文短指令 ASR 增强**：评估 `DictationTranscriber(.shortForm)` 与可选本地/云端中文 ASR 后端。
- [ ] **可选跨应用语义桥**：在统一定位抽象下按需接入 `.semanticBridge`（如 Chromium/Electron CDP）。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
