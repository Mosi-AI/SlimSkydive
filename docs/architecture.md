# OpenSkydive 系统架构与工程设计文档

本文档描述 **OpenSkydive (`v0.5.0`)** 当前已落地的真实系统架构、模块职责、流式动作协议与底层 macOS 人机协同机制。

> 背景研究与逆向资料请参阅：
> - [skydive-architecture-analysis.md](./skydive-architecture-analysis.md) — OpenAI `Skydive.app` 客户端全双工架构分析
> - [skydive-inference-speed-analysis.md](./skydive-inference-speed-analysis.md) — 云端推理极低延迟与推测解码原理分析
> - [open-skydive-blueprint.md](./open-skydive-blueprint.md) — 从零复刻的第一性原理蓝图

---

## 1. 设计目标与核心原则

传统桌面 Computer Use Agent 普遍受困于 **“按需截屏慢、JSON Tool Call 冗长、抢占物理鼠标、抢夺前台窗口焦点、语音播报打断音乐”** 五大体验痛点。OpenSkydive 采用 **纯原生 Swift 6 单进程架构（零第三方依赖、零 MCP/IPC 跨进程转发）**，围绕五条核心工程原则构建：

1. **常驻 GPU 屏幕流（0ms 取帧冷启动）**：后台维持 10fps `ScreenCaptureKit` (`SCStream`) 最新帧缓冲，利用 `SCContentFilter` 将自身悬浮面板与虚拟光标层从截图中物理隐身。
2. **行级/字符级流式微 DSL（边吐边做）**：摒弃 JSON Function Calling，模型每输出一行 `\n` 立即派发执行；遇到 `text ` 前缀按字符 delta 实时键入目标窗口。
3. **本地反射短路 + 视觉与 AX 混合接地**：高频单意图指令（滚动/刷新/切标签/启动应用）走 `<5ms` 本地零大模型反射路由；复杂任务结合边缘刻度轻量截图（`~100KB`）与 `48ms` 预算的 `AXUIElement` 精确控件中心点。
4. **虚拟光标不抢手 + 无焦点悬浮面板**：AI 拥有独立的全屏透明穿透青色虚拟光标，物理鼠标仅在点击瞬间的批处理窗口内做毫秒级微借还；HUD 采用 `.nonactivatingPanel`，绝不抢走浏览器或编辑器焦点。
5. **全双工「只听不说」静默语音**：仅采集麦克风音频流并实时转写为操控指令，不接管扬声器、不播报废话、支持任务执行中途随时插话改向（Live Steering）与语音急停。

---

## 2. 全链路系统数据流

```mermaid
flowchart TB
    subgraph Inputs["用户输入入口"]
        HK["GlobalHotKey\n⌥Space 呼出面板 / ⌥V 语音开关"]
        HUD["FloatingComposerPanel\n(.nonactivatingPanel 无焦点悬浮窗)"]
        MIC["LiveAudioEngine\n纯采集 AVAudioEngine (48k->16k PCM + 自适应门限)"]
        LIVE["GeminiLiveSession\nBidi WebSocket 静默实时转写 + 幻觉过滤"]
    end

    subgraph Session["AgentSession (核心编排与状态机)"]
        REFLEX["LocalReflexRouter\n<5ms 零大模型原子动作短路"]
        CTX["RollingContext\n滑窗上下文 (仅保留最近 2 帧图像 + 多轮对话记忆)"]
        LOOP["Anti-Loop Detector\n重复无效动作检测与破环提示"]
    end

    subgraph Perception["视觉与辅助功能感知"]
        SCS["ScreenStream\n常驻 10fps SCStream + 1280px 边缘刻度 JPEG"]
        MAP["CoordinateMapper\n多屏负坐标 <-> 0..1000 归一化映射"]
        AXI["AccessibilityInspector\n48ms 交互控件提取 + 全屏伴生窄窗过滤"]
    end

    subgraph Brain["流式推理与解码"]
        TX["GeminiTransceiver\nHTTP/2 连接预热 + Google /v1beta & OpenAI SSE"]
        DSL["StreamingDSLParser\n逐行即时派发 + Instant Typing 字符流"]
    end

    subgraph Control["非抢占式控制与安全栅栏"]
        EXEC["ActionExecutor\n0.0ms 抑制消除 + 0x534B5944 魔数 + 批级微借还"]
        OVL["OverlayCanvasPanel\n全屏点击穿透 AI 青色虚拟光标 & 点击涟漪"]
        TAP["InputInterruptionMonitor\n独立高优线程 CGEventTap + Esc/⌘. 硬件急停"]
    end

    HK --> HUD
    HK --> LIVE
    MIC --> LIVE
    HUD -->|"文本指令"| REFLEX
    LIVE -->|"完整语音指令 / 飞行中改向"| REFLEX
    LIVE -->|"语音 '停一下'"| Session

    REFLEX -->|"<5ms 命中单意图"| EXEC
    REFLEX -->|"复合视觉任务"| Session

    SCS --> CTX
    MAP --> SCS
    AXI --> CTX
    LOOP --> CTX
    CTX --> TX
    TX -->|"SSE Token Chunks"| DSL
    DSL -->|"DSLAction 流"| EXEC
    EXEC --> OVL
    TAP -->|"真实人类鼠标坐标"| EXEC
    TAP -->|"Esc / ⌘. 递增代际栅栏"| Session
```

---

## 3. 代码目录与模块职责

工程采用 Swift Package Manager 划分为核心库 **`OpenSkydiveCore`**（可独立测试与复用）与原生桌面宿主 **`OpenSkydive`**：

| 模块路径 | 核心职责 |
| --- | --- |
| `Sources/OpenSkydiveCore/ScreenStream.swift` | 常驻 `SCStream` 屏幕帧缓冲、目标显示器锁定、边缘 `0..1000` 刻度与虚拟光标十字准星绘制 |
| `Sources/OpenSkydiveCore/CoordinateMapper.swift` | `0..1000` 归一化坐标与 macOS 多显示器全局 Quartz 坐标（含负原点副屏、竖屏）双向转换 |
| `Sources/OpenSkydiveCore/AccessibilityInspector.swift` | 过滤全屏伴生窄条窗口（`NSToolbarFullScreenWindow`）、`kAXRaiseAction` 跨屏聚焦、48ms 交互元素坐标提取与滚轮安全点修正 |
| `Sources/OpenSkydiveCore/LocalReflexRouter.swift` | `<5ms` 本地确定性反射路由（上下滚动、置顶/置底、刷新、前进后退、标签页管理、纯应用启动） |
| `Sources/OpenSkydiveCore/MicroDSL.swift` | `DSLAction` 枚举定义与 `StreamingDSLParser` 行级/字符级增量流式解析器 |
| `Sources/OpenSkydiveCore/GeminiTransceiver.swift` | Google Gemini `/v1beta` 原生 SSE 与 OpenAI `/v1/chat/completions` 兼容 SSE 双通道收发器、连接预热与 `RollingContext` 滑窗压缩 |
| `Sources/OpenSkydiveCore/ActionExecutor.swift` | 独立 AI 虚拟指针维护、`localEventsSuppressionInterval = 0.0`、批级焦点保持与物理光标毫秒级归还、0.4ms Unicode 直输 |
| `Sources/OpenSkydiveCore/InputInterruptionMonitor.swift` | 独立 `.userInteractive` 线程 `CGEventTap`：过滤 `0x534B5944` 合成事件、追踪真人物理光标、响应 `Esc` / `⌘.` 硬件急停 |
| `Sources/OpenSkydiveCore/LiveAudioEngine.swift` | 纯麦克风采集 `AVAudioEngine`、自适应环境底噪门限、`48kHz -> 16kHz` 抗混叠降采样、音频外设热插拔监听 |
| `Sources/OpenSkydiveCore/GeminiLiveSession.swift` | Gemini Live `BidiGenerateContent` WebSocket 静默语音转写、中日韩与外语歌词幻觉过滤、半句等待与语音急停检测 |
| `Sources/OpenSkydiveCore/AgentSession.swift` | 多步感知-推理-执行主循环、多轮对话记忆、飞行中指令热替换（`activeRunID` 代际隔离）与死循环自愈 |
| `Sources/OpenSkydiveCore/PermissionHelper.swift` | 辅助功能与屏幕录制 TCC 权限实时检测、系统设置直达引导与重授权辅助 |
| `Sources/OpenSkydive/FloatingComposerWindow.swift` | `.nonactivatingPanel` 毛玻璃悬浮窗、一键模型切换胶囊、可展开/复制/点击链接的多行回答卡片与可视化配置抽屉 |
| `Sources/OpenSkydive/OverlayCanvasPanel.swift` | 全屏透明穿透虚拟光标渲染层（平滑飞行动效、动作状态胶囊、点击双层波纹、滚轮脉冲） |
| `Sources/OpenSkydive/GlobalHotKey.swift` | Carbon 全局快捷键注册（`⌥Space` 呼出/隐藏面板，`⌥V` 切换全双工语音） |
| `Sources/OpenSkydive/OpenSkydiveMain.swift` | 应用生命周期、菜单栏图标、跨屏目标应用追踪及 CLI 单次任务入口 |

---

## 4. Streaming Micro-DSL 动作协议规范

为最大化首动作速度（Time-to-First-Action），模型输出直接采用无 Markdown 包裹的纯文本微 DSL：

| 指令语法 | 语义说明 | 流式执行特性 |
| --- | --- | --- |
| `click X,Y` / `double_click X,Y` / `right_click X,Y` | 在归一化坐标 `(X, Y) ∈ [0,1000]²` 处点击 | 读到行尾 `\n` 立即执行 |
| `move X,Y` / `move +dX,-dY` | 移动 AI 青色虚拟光标（绝对或相对偏移） | 纯虚拟层移动，零物理鼠标触碰 |
| `drag X,Y` | 从当前虚拟光标位置拖拽至 `(X, Y)` | 插值平滑拖拽，自动避让真人按键期 |
| `scroll dY,dX` / `scroll down 800` | 在目标窗口安全内容区滚动（自动避开顶部标签栏死区） | 分步平滑像素滚轮脉冲 |
| `text <任意中英文内容>` | 向焦点输入框键入文本 | **Instant Typing**：读到 `text ` 后每收到 1 个字符立即注入 |
| `press <key>` | 单键敲击（如 `return`, `tab`, `escape`, `up`, `down`） | 读到 `\n` 立即执行 |
| `hotkey cmd+l` / `hotkey cmd+shift+]` | 组合快捷键（浏览器地址栏跳转首选 `cmd+l` / `cmd+t`） | 自动匹配键码与修饰键标志，结束必释放 |
| `open <AppName>` | 通过系统原生接口直接唤起并前置应用（如 `open Google Chrome`） | 激活后自动建立盲点栅栏等待新画面 |
| `inspect` / `inspect X,Y` | 按需请求目标局部区域的精细 `AXUIElement` 控件表 | 下一帧自动挂载高密度无障碍坐标 |
| `wait <ms>` | 显式等待界面过渡（上限截断保护） | 异步非阻塞休眠 |
| `ask <问题>` | 遇到登录/支付/高风险操作暂停并请求用户确认 | 展开黄色确认卡片 |
| `done <单行或多行总结>` | 任务完成或回答用户提问（支持多行列表与 URL 链接） | 聚合完整多行文本后展示于可复制回答卡片 |

---

## 5. 关键底层工程细节

### 5.1 全屏多显示器窗口精准锁定
macOS 应用在进入全屏模式（如副屏上的全屏 Google Chrome）时，会在 `CGWindowListCopyWindowInfo` 中额外暴露一个高度约 `80~160pt` 的 `layer = 0` 伴生工具栏窗口（`NSToolbarFullScreenWindow`）。`AccessibilityInspector.topmostWindow(in:)` 通过最小内容尺寸阈值（`≥ 240×220`）与同进程最大可视面积准则锁定真正的主内容窗口，并配合 `kAXRaiseAction` + `kAXMainAttribute` 确保在 3 显示器同开多浏览器窗口时精准命中目标屏幕窗口。

### 5.2 非抢占式物理光标「批级焦点借还」
macOS 的 `CGEvent` 点击依赖底层窗口服务器的瞬时光标命中测试，且 `CGWarpMouseCursorPosition` 默认会触发 **250ms 硬件鼠标冻结**。OpenSkydive 通过三步消除抢手感：
1. 初始化时将 `CGEventSource.localEventsSuppressionInterval` 强制设为 **`0.0`**，彻底解除硬件鼠标冻结；
2. `InputInterruptionMonitor` 在全局 `CGEventTap` 中忽略携带魔数 `0x534B5944` (`"SKYD"`) 的合成事件，持续记录真人鼠标的真实物理轨迹；
3. 在 `click -> text -> press return` 同一动作批次内，通过 `beginActionBatch` / `endActionBatch` 稳住被点输入框的跨屏焦点（预留 `28ms` 供浏览器 WebProcess 提交异步 `<input>` 焦点），批次结束瞬间将硬件光标归还至真人最新坐标，而视觉上用户全程只看到青色 AI 虚拟光标平滑飞行与点击。

### 5.3 固定本地代码签名证书持久化 TCC 权限
macOS 的「辅助功能」、「屏幕录制」与「麦克风」权限均绑定于应用签名 Designated Requirement。若使用默认临时 ad-hoc 签名（`codesign --sign -`），每次修改代码重编译后二进制 CDHash 变化都会导致系统权限静默失效。`scripts/setup-cert.sh` 在本机登录钥匙串生成受信任的 `"OpenSkydive Local Dev"` 代码签名证书，`scripts/build-app.sh` 自动检测并使用该证书签名，实现一次授权、后续无限次重编译永久免弹窗。
