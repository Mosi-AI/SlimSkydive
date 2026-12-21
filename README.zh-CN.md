<div align="center">

<img src="docs/assets/logo.png" width="96" height="96" alt="SlimSkydive Logo" />

# SlimSkydive

**面向 macOS 的原生 Swift 6 实时桌面协作助手**

语音优先 · 亚秒级响应 · 主屏严格隔离 · 零硬编码补丁

[![Platform](https://img.shields.io/badge/macOS-14%2B-111827?style=flat-square)](#快速开始)
[![Swift](https://img.shields.io/badge/Swift-6.0%20Strict%20Concurrency-F05138?style=flat-square)](#系统架构)
[![官网](https://img.shields.io/badge/项目官网-在线演示视频-24DBB8?style=flat-square)](https://mosi-ai.github.io/SlimSkydive/)
[![Release](https://img.shields.io/badge/Release-v0.9.0-2563EB?style=flat-square)](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.0)
[![Latency](https://img.shields.io/badge/端到端延迟-660--930ms-10B981?style=flat-square)](#性能实测)
[![Checks](https://img.shields.io/badge/SlimSkydiveChecks-101%20Passed-059669?style=flat-square)](#2-从源码编译与验证)
[![License](https://img.shields.io/badge/License-MIT-3B82F6?style=flat-square)](LICENSE)

[English](README.md) · **简体中文**

[官网与视频演示](https://mosi-ai.github.io/SlimSkydive/#demos) · [下载 Release](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.0) · [架构文档](ARCHITECTURE.md) · [技术调研](docs/RESEARCH.md) · [快速开始](#快速开始)

</div>

---

`SlimSkydive` 是一款使用纯原生 **Swift 6（Strict Concurrency）** 从零构建的 macOS 实时多模态桌面协作应用。开启一次会话即可持续听懂语音、以 30 fps 实时观测主屏、融合系统无障碍树与端侧神经网络视觉理解界面、与你并肩操作电脑，并在任意时刻毫秒级响应开口打断、中途改口或物理键鼠接管。

### 设计原则

- **零特判（Zero Case-Specific Hacks）**：不针对任何特定应用或网页写硬编码补丁；感知、定位、输入、滚轮与闭环纠偏全部建立在操作系统窗口服务与视觉反馈不变量之上。
- **主屏隔离（Primary-Display Invariant）**：多显示器环境下严格只采集与操作 Mac 主屏（`CGMainDisplayID`），所有合成指针硬钳制在主屏安全矩形内，绝不误触副屏。
- **冻结核心（Frozen-Core Reliability）**：零 AppKit 依赖纯逻辑核心 `SlimSkydiveCore` 由 **101 项只增不减的自动化回归检查（`FROZEN-A ~ FROZEN-X`）** 守护。

---

## 目录

- [界面预览](#界面预览)
- [核心能力](#核心能力)
- [系统架构](#系统架构)
- [核心工程亮点](#核心工程亮点)
- [性能实测](#性能实测)
- [快速开始](#快速开始)
- [交互模式与安全护栏](#交互模式与安全护栏)
- [WebRTC 边界与演进路线](#webrtc-边界与演进路线)
- [开源协议](#开源协议)

---

## 界面预览

> **完整 4 段 1080p 60 fps 实拍演示视频**（三仙归洞 Lv 1 / Lv 2、Chrome 与 arXiv 论文、VS Code 实时编程）请前往 **[项目官网演示区](https://mosi-ai.github.io/SlimSkydive/#demos)** 观看。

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

## 核心能力

| 维度 | 核心能力说明 |
|---|---|
| **实时主屏感知** | `ScreenCaptureKit` 30 fps 采集 Mac 主屏（`CGMainDisplayID`，本地 **`1344×756`**），合成层自动排除自身 HUD/标注（零视觉自污染），`32×18` 亮度差分过滤时钟跳秒与光标闪烁；内置 **`30s` / `560` 变化帧（`960` 条目）** 零拷贝 CoW 环形缓冲。 |
| **混合双模感知** | **原生 / Web / IDE 窗口**：内容优先无障碍树遍历 + WindowServer Z-Order 遮挡剔除 + `AXUnknown` 自定义控件解盲；<br/>**自绘 / 无 AX 窗口**（Qt、DirectUI、Flutter、`<canvas>`、WebGL、游戏）：并行调用 **Apple Neural Engine (`Vision`)** 硬件 ROI OCR（含 `.sparseInterior` 稀疏画布兜底）与 IoU 空间去重。 |
| **三通道定位 (`ClickChannel`)** | 统一解析链路：`AXUIElement`（2D CSG 最大净空表面求解 + 命中归属校验 + `invoke_menu`）→ `Vision OCR` → 高清 ROI 放大点击；上传帧按 `28×28` ViT Patch 对齐至 **`1064×588`**，叠加 `0..1000` 边缘刻度尺与上一拍 `⊕` 落点准星。 |
| **30 fps 时序追踪与安全门禁** | `TemporalObserver` 采用按 X 分带的 **2×2 正则化 Lucas-Kanade 光流**区分纯纵向抬升与横向/弧线交换，结合双尺度模板追踪与清洁静置帧 `±18px` 重锚定锁定高速动态终态；`TemporalEpistemicGate` 硬拦截自动观测轮次的盲点误点击。 |
| **流式神经语音与纠偏** | 支持 macOS 26+ 原生 **`SpeechAnalyzer` / `SpeechDetector`**（兼容 `SFSpeechRecognizer`），注入主屏控件词与全量本机应用热词，经 `EntityGrounder` 完成跨模态音似锚定；**默认高稳态非全双工模式**，实验性全双工支持手动切换。 |
| **真实多轮记忆与执行** | 维护真实多轮 `messages[]` 对话（仅 `N - 1` 轮保留 `672×378` 轻量缩略图，更早帧自动剥图）；读写分离并回传不可变动作回执与 `UIElementDelta`；支持单行框 `clearFirst` 重输、双层 IME 免疫文本注入与触控板手势相位平滑滚轮。 |
| **非侵入 HUD 与护栏** | 实时语音会话自动收缩为顶部居中 `436×40pt` 灵动胶囊（执行期自动鼠标穿透）；常规自动放行、密码框硬拒绝、支付/删除/外发/高危命令必拦（支持语音确认/取消）；双击 `Esc` 随时 `0ms` 急停。 |
| **多模型后端与调试看板** | 默认接入 **DeepSeek V4.1 Flash（`deepseek-flash` SSE）**，同时支持 Codex 持久守护进程、OpenAI Responses WS、Anthropic Claude、Google Gemini、Ollama 本地模型及任意 OpenAI 兼容接口；内置 `⌘D` 全链路耗时与 Trace 看板。 |

---

## 系统架构

### 高层架构总览（High-Level）

```mermaid
flowchart LR
    User["用户 (语音 / 键鼠 / 双击 Esc)"]
    Screen["Mac 主屏 (CGMainDisplayID)"]
    Perceive["混合感知与时序追踪"]
    Agent["多轮记忆与模型推理"]
    Safety["安全与认知门控"]
    Act["桌面执行与 HUD 反馈"]

    User -->|"自然语音指令"| Agent
    User -->|"0ms 急停 / 打断 / 接管"| Safety
    Screen -->|"30fps 画面 + AX 树"| Perceive
    Perceive -->|"SoM 帧 / 控件 / 轨迹"| Agent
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

    subgraph Perception["2. 混合感知与时序引擎"]
        AX["AXInspector (Z-Order 遮挡剔除 / 2D CSG)"]
        Vision["VisionPerception (ANE ROI / .sparseInterior OCR)"]
        Cache["WorldStateCache + ClickChannel (版本化 #ID 句柄)"]
        SoM["SoMAnnotator (1064x588 / #ID / 刻度尺 / 准星)"]
        Temporal["TemporalObserver (2x2 Lucas-Kanade 光流 / 双尺度追踪)"]
    end

    subgraph Brain["3. 编排、记忆与推理"]
        Session["SessionController (多轮 messages / UIElementDelta / AUTO_REARM)"]
        SM["TurnStateMachine (死动作 / LOOP_GUARD / 周期复位)"]
        Router["ModelRouter (DeepSeek SSE 早停 / Codex / OpenAI WS / Claude / Gemini / Ollama)"]
    end

    subgraph Exec["4. 安全门控与桌面执行"]
        Policy["SafetyPolicy (常规放行 / 密码硬拒 / 高危必拦)"]
        Epistemic["TemporalEpistemicGate (盲点误点硬拦截)"]
        Gate["ActionGate (原子执行与抢占门控)"]
        Actuator["DesktopActuator (CGEvent / 事务剪贴板 / 手势滚轮)"]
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
    Session <-->|"1064x588 单帧 + N-1 缩略图 / 流式 JSON"| Router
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
├── .github/workflows/release.yml  # macOS arm64 自动回归检查 (release 模式) 与 .dmg/.zip 打包流水线
├── Package.swift                  # Swift 6.0 包定义 (SlimSkydiveCore / SlimSkydive / SlimSkydiveChecks)
├── ARCHITECTURE.md                # 系统架构与实时控制链路详述
├── Resources/Info.plist           # 应用包配置与 macOS TCC 权限说明
├── Sources/
│   ├── SlimSkydiveCore/                 # 零 AppKit 核心域：几何、2D CSG、ClickChannel、时序追踪、动作护栏、Prompt 与状态机
│   ├── SlimSkydive/                # macOS 原生宿主：采集、缓存、AX/Vision、TemporalObserver、SoM、语音、路由、执行、HUD、调试
│   └── SlimSkydiveChecks/               # 101 项无 GUI 确定性回归检查（FROZEN-A ~ FROZEN-X）
├── docs/
│   ├── assets/                    # 应用图标 (logo.png) 与界面预览截图
│   └── RESEARCH.md                # OpenAI Skydive 机制考证与同类开源工作对比
└── scripts/                       # build-app.sh 编译签名打包 & icon.swift 矢量图标生成
```

---

## 核心工程亮点

1. **极速 SSE 推理与协议容错**：会话启动即并行预热 TLS，默认对接 **`deepseek-flash`**（`thinking: disabled`）与紧凑无 `null` JSON 契约（单轮仅 `~25–35 tokens`）；增量括号平衡 SSE 早停消除尾部冗余等待，快速结构化续步保持 `.none` 推理深度以维持亚秒级 TTFT，上游 `effort != .none` 偶发空内容时自动以 `ReasoningEffort.none` 回退重试一次。
2. **真实多轮 `messages[]` 记忆（`v0.9`）**：采用 Option-A 视觉锚点保留策略（仅上一轮 `N - 1` 保留 `672×378` 轻量缩略图，更早历史自动剥图）；读写工具分离并回传不可变动作回执与 `UIElementDelta` 前后差分，单行框（含单行 `<textarea rows="1">`）支持 `clearFirst` 清空重输。
3. **30 fps 因果时序观测与认知门禁（`v0.9`）**：`PrimaryScreenStream` 内置 `30s` / `560` 变化帧零拷贝 CoW 环形缓冲与 `causalEpisodeFloorMs` 单调水位线；`TemporalMotionGate` 使用按 X 分带的 **2×2 正则化 Lucas-Kanade 光流**区分纵向抬升与横向/弧线交换，结合双尺度模板追踪与清洁静置帧 `±18px` 重锚定。默认“帮我玩一局”赢/输 1 次即停；显式 `"watch": true` 或开启 HUD 连续模式时触发 `0ms` `AUTO_REARM`；`TemporalEpistemicGate` 硬拦截未验证盲点误点击，动态周期后调用 `resetLoopHistoryForNewObservedCycle()` 避免误触 `LOOP_GUARD`。
4. **混合双模感知与 Z-Order 遮挡剔除**：`AXInspector` 结合 `CGWindowListCopyWindowInfo` 剔除被遮挡的底层“幽灵控件”，支持右键 `AXMenu`、标签页内嵌关闭按钮、列表行与 `AXHelp` 提取；稀疏 AX / `<canvas>` 窗口并行启用端侧 ANE `VisionPerception` 硬件 `regionOfInterest` 与 `.sparseInterior` OCR，经 IoU 去重防止背景串扰。
5. **ViT Patch 对齐与归一化坐标锚定**：本地采集保持 `1344×756` 保证 OCR 精度，云端编码按 `28×28` ViT Patch 对齐至 **`1064×588`**（`38×21` patch，节省约 33% 视觉 Token 且无补零浪费）；全链路统一 `0..1000 × 0..1000` 空间，搭配边缘刻度尺与上一拍 `⊕` 落点准星提供直观视觉纠偏。
6. **双层 IME 免疫输入与手势相位滚轮**：单行文本（`<=160` UTF-16 字符且无换行）直接派发硬件 Unicode 字符流（不触碰剪贴板、不拆代理对、绕过中文拼音预编辑）；多行或长文本走串行化事务剪贴板（瞬态标记 + `⌘V` + 无感还原）；滚轮显式指定方向并发送完整 `kCGScrollPhaseBegan → Changed → Ended` 相位。
7. **默认稳态非全双工（可选实验性全双工）**：默认运行非全双工模式消除无效投机请求与断句串扰，结合实词确认两段式打断与 `EntityGrounder` 跨模态热词纠偏；实验性全双工（`WorldStateCache` 预热、`180ms` 微停顿投机预推理与可逆子句流水线）可在设置中手动切换。
8. **闭环核验与执行期鼠标穿透**：`status: "completed"` 后 `240ms` 内通过 `LumaSignature.hasAnyLocalizedFeedback` 校验局部变化，完全 `0` 变化时自动触发复核；顶部灵动胶囊执行期间自动开启 `ignoresMouseEvents = true`，不遮挡屏幕顶部标签栏操作。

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
| 安全门控 + 桌面动作执行 | `69 – 260 ms` | 快捷键 `~69ms`、点击 `~105–150ms`、滚动/输入 `~140–260ms` |
| **端到端（说完话 → 动作完成）** | **`660 – 930 ms`** | **稳定进入亚秒级实时闭环** |

| 指标 | 初版基线（冷进程 + 双图 + 冗余 Schema） | `v0.9.0`（热连接 SSE + 单帧 SoM + 时序追踪） | 提升 |
|---|---:|---:|---|
| 模型推理总耗时 | `~5,800 – 6,500 ms` | **`470 – 675 ms`** | **~10× 更快** |
| 端到端单轮耗时 | `~6,800+ ms` | **`660 – 930 ms`** | **~8× 更快** |
| 自绘/无 AX 窗口可用 `#ID` | `0 – 1` | **`20 – 65+`** | 零偏移命中 |
| 高速动态追踪与防误点 | 不支持 | **30s CoW + Lucas-Kanade + 认知门禁** | 多局闭环通过 |

---

## 快速开始

### 1. 直接下载预编译安装包

前往 [GitHub Releases](https://github.com/Mosi-AI/SlimSkydive/releases/tag/v0.9.0) 下载 `.dmg` 或 `.zip`：

```bash
# CI 包为开源 Ad-hoc 签名，首次启动前清除隔离属性即可
xattr -cr /Applications/SlimSkydive.app
open /Applications/SlimSkydive.app --args --debug
```

### 2. 从源码编译与验证

环境要求：**macOS 14.0+**（Apple Silicon 推荐；macOS 26+ 自动启用原生 `SpeechAnalyzer` / `SpeechDetector`）与 **Swift 6.0+**（Xcode 16/26+ 或 Command Line Tools）。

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

> **本地高频调试提示**：在「钥匙串访问」创建自签名代码签名证书 `OpenSkydive Local Dev`，之后使用 `SIGN_IDENTITY="OpenSkydive Local Dev" ./scripts/build-app.sh`，重打包可持久保留屏幕录制与辅助功能 TCC 授权。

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
- **灵动胶囊**：开启 `🎙 开启实时协作` 后顶部面板收缩为 `436×40pt` 单行胶囊；点击 `⌨️` 或按 `⌃⌥ Space` 可随时展开文字输入。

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
- [ ] **实验性全双工稳态化**：收敛并听断句与投机命中率，成熟后替代默认非全双工路径。
- [ ] **跨应用语义桥与工作流记忆**：在统一 `ClickChannel` 抽象下可选接入 `.semanticBridge`（如 Chromium/Electron CDP）与通用偏好记忆。

---

## 开源协议

本项目基于 [MIT License](LICENSE) 开源。
