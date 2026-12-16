# Open-Skydive 从零开始的架构蓝图与实战路线

> 基于对 OpenAI `Skydive.app`（`26.1213.1002518`）的逆向分析提炼。
> 目标：在不依赖 OpenAI 私有 `realtime/sd` 内部集群的前提下，用公开多模态/Realtime API 或自托管推理引擎，最大化复刻 Skydive 的**亚秒级响应体感**与**不抢焦点的人机协同体验**。

---

## 一、第一性原理：什么决定了你的 Demo 能不能像 Skydive 一样快？

不要从复杂的 UI、MCP Server 或多进程架构开始。Skydive 快的本质只有五件事，**从第一行代码就要做对**：

1. **必须是单进程原生 macOS Swift App（Swift 6 + AppKit `NSPanel` + SwiftUI）**
	 - 只有原生进程才能零拷贝跑 `ScreenCaptureKit`、用 `SCContentFilter` 让自己的悬浮窗对模型“隐身”、用 `.nonactivatingPanel` 做到呼出输入框不抢走目标 App 焦点、用 `<1ms` 的 `CGEvent` + `CGEventTap` 做到极速注入和真人碰鼠标瞬间急停。
2. **绝不按需截屏，而是“常驻 `SCStream` 内存最新帧”**
	 - App 启动后后台常驻一条低开销 `SCStream`，内存里永远躺着最新一帧画面（并把当前鼠标光标画在画面上），模型需要看屏幕时 **取帧耗时 = 0 ms**。
3. **绝不用 JSON Tool Calling，改用“纯文本行式微 DSL + 流式逐行执行”**
	 - 让模型直接吐极简文本行（每次点击仅 4~6 tokens），客户端按 `\n`（对于 `text ` 甚至按字符 delta）**边收流边执行**，不等整轮回复结束。
4. **绝不每步抓 AX 树，绝不堆积历史图片**
	 - 默认纯视觉坐标驱动（仅提供按需 `inspect` 指令兜底）；上下文里**永远只保留最近 2~3 张截图**，旧轮次只留文本动作日志（滑窗 Compaction），把云端 Prefill 压到最轻。
5. **连接预热 + 零/极低思考档位（`reasoning_effort: none / minimal`）**
	 - 在按下呼出快捷键、用户还在打字时，提前预热/保活 WebSocket 或 HTTP/2 TLS 连接；GUI 常规操作一律关闭长思维链，并允许单帧一次性输出多步连续动作（Batching）。

---

## 二、极简五模块架构设计（对标官方模块，裁剪至 MVP）

```text
OpenSkydive/
├── App/
│   └── OpenSkydiveApp.swift          # 常驻菜单栏 + 全局快捷键 (CarbonHotKey)
├── Capture/                          # [对标 DesktopCapture / DesktopVideo]
│   ├── ScreenStream.swift            # 常驻 SCStream (排除自身 App 窗口) + 合成鼠标箭头
│   └── CoordinateMapper.swift        # 模型归一化坐标 (0..1000) <-> macOS 屏幕逻辑点换算
├── Brain/                            # [对标 SkydiveTransceiver / SkydiveAppSession]
│   ├── ModelTransceiver.swift        # 协议抽象：支持预热流式 WS/SSE API 或 Live/Realtime 视频流
│   ├── MicroDSLParser.swift          # 流式解析器：按行/按字符 delta 实时吐出 ActionEvent
│   └── RollingContext.swift          # 滑动窗口上下文：仅保留最近 2 帧图 + 已确认命令文本
├── Control/                          # [对标 DesktopControl / PhysicalInputMonitor]
│   ├── ActionExecutor.swift          # CGEvent 注入 (0.25ms 键入, Unicode 直输, 帧代际栅栏)
│   ├── InputInterruptionMonitor.swift# CGEventTap 区分合成事件与真人键鼠，真人一动立即急停释放
│   └── OnDemandInspector.swift       # 仅收到 `inspect` 时抓取前台窗口精简 AXUIElement 树
└── UI/                               # [对标 LauncherPanel / DesktopDrawingOverlay]
    ├── ComposerPanel.swift           # NSPanel(.nonactivatingPanel) 不抢焦点悬浮输入框
    └── OverlayCanvasPanel.swift      # 全屏透明点击穿透层 (ignoresMouseEvents=true)：画虚拟光标、涟漪与圈画批注
```

---

## 三、四个核心工程细节（避开 90% 的坑）

### 1. 微 DSL 协议设计（替代 JSON Function Calling）

在 System Prompt 中约束模型只输出如下紧凑行式指令（每行一条，无 Markdown 代码块包裹）：

```text
move 500,320
click
click right
double_click
drag 680,450
scroll -300,0
text 腾讯会议
press return
hotkey cmd+space
wait 200
box 450,290,550,350 "点击这里"
inspect
done "已为你打开并搜索腾讯会议"
```

- **流式加速点**：
	- `MicroDSLParser` 每读到一个 `\n` 就立即派发该行指令，无需等待模型生成完整个批次。
	- 当检测到某行以 `text ` 开头时，直接进入 `InstantTyping` 状态，后续每收到一个 UTF-8 字符串 chunk 就立刻调 `CGEventKeyboardSetUnicodeString` 敲进目标窗口！

### 2. 坐标系统一：用 `0..1000` 归一化坐标规避 Retina 缩放坑

- macOS 有 Retina `2x` 物理像素与桌面逻辑点（Points）之分，多显示器还有负坐标偏移。
- **最佳实践**：
	1. `ScreenStream` 将当前主控屏幕画面缩放到如 `1280×800`（JPEG quality `0.65`，体积仅 60~120 KB），并在编码前用 CoreGraphics 在当前鼠标位置画一个高对比度光标箭头。
	2. 告诉模型画布坐标范围为 `x ∈ [0, 1000], y ∈ [0, 1000]`。
	3. 客户端执行时直接线性映射到目标 `NSScreen.frame` 的 `CGEvent` 全局桌面逻辑坐标，彻底与图片分辨率和 Retina 倍率解耦。

### 3. 如何用 `CGEventTap` 精确区分“模型点的”与“真人点的”？

这是复刻 Skydive 丝滑打断的关键小技巧：
- 给 `ActionExecutor` 发出的每一个 `CGEvent` 都打上自定义魔数签名：

	```swift
  let kSyntheticEventMagic: Int64 = 0x534B_5944 // "SKYD"
  event.setIntegerValueField(.eventSourceUserData, value: kSyntheticEventMagic)
  ```

- 在 `InputInterruptionMonitor` 的全局 `CGEventTap` 回调里检查：

	```swift
  if event.getIntegerValueField(.eventSourceUserData) == kSyntheticEventMagic {
      return Unmanaged.passUnretained(event) // 是我们自己注入的动作，放行
  }
  // 否则是真人的物理键鼠输入！
  // 1. 立即递增 frameGeneration（作废队列中尚未执行的旧指令）
  // 2. 释放所有当前 held 的按键/修饰键/鼠标键
  // 3. 进入 500ms 静默退让期，静默期满后抓一帧新图继续
  ```

### 4. 模型后端怎么选？（分两步走）

- **第一阶段（最快跑通，效果已经很惊艳）**：
	- 使用支持 **持久连接（WebSocket / HTTP2 Keep-Alive）+ 流式输出 + 可关思考（`reasoning_effort: "none"` / `"low"` 或 Flash 级低延迟多模态模型）** 的接口（如 OpenAI Responses/Realtime WebSocket、Gemini Live / Flash 流式接口）。
	- 在用户按下呼出快捷键的瞬间就发起连接预热（TLS 握手提前完成），用户敲完回车立刻把内存里早已就绪的 JPEG 帧发出去。
- **第二阶段（逼近原版 Skydive 百毫秒级推理极限）**：
	- **路径 A（原生实时流 API）**：接入 Gemini Live API / OpenAI Realtime API 的连续视频帧 + 双向语音流。
	- **路径 B（自托管专用引擎，最接近原版原理）**：用 **SGLang / vLLM** 部署专门的 GUI 视觉动作小模型（如 `UI-TARS` / `Qwen2.5-VL-7B` 微调微 DSL），打开 **RadixAttention / Prefix Caching**（对应常驻热 KV Cache）+ **EAGLE / N-gram Speculative Decoding**（针对 `move/click/press` 极低熵微 DSL 可获得 2.5x~3.5x 解码提速），单步推理可轻松压进 **80~180 ms**！

---

## 四、建议的四步动手节奏（从今天就能跑起来）

### Milestone 1：半天跑通“极速内核闭环”（无复杂花哨 UI）

- 搭建 Swift Package 可执行工程（申请 `Screen Recording` 与 `Accessibility` 权限）。
- 实现 `ScreenStream`（常驻采集 + 画光标 + 导出 1280px JPEG）+ `ActionExecutor`（`CGEvent` + 魔数标记 + `CGEventKeyboardSetUnicodeString`）+ `InputInterruptionMonitor`（真人动鼠标或双按 `Esc` 急停）+ `MicroDSLParser`。
- 接通流式多模态 API（滑窗保留最近 2 张图），跑通：“打开浏览器搜索腾讯会议”“打开计算器算 123*456”。
- **优化目标**：把“回车 → 屏幕上鼠标开始动”的首动作延迟压到 **500 ms 以内**。

### Milestone 2：不抢焦点的悬浮窗与透明画布（1~2 天）

- 实现全局快捷键呼出 `.nonactivatingPanel` 悬浮输入框（打字时后台 App 焦点不变）。
- 用 `SCContentFilter(desktopIndependentWindow:)` 或 `excludingApplications` 将自身面板和画布排除出模型视野。
- 加上全屏点击穿透 `OverlayCanvasPanel`，渲染模型虚拟光标移动轨迹、点击波纹以及 `box` / `label` 屏幕圈画引导功能。

### Milestone 3：按需 `inspect` 与状态自愈（1~2 天）

- 实现精简版 `OnDemandInspector`：只有模型输出 `inspect` 时，才用 `AXUIElementCopyMultipleAttributeValues` 拉取前台窗口可见可交互控件的 `(role, title, frame)`，帮模型攻克极小图标或密集列表。
- 加入执行超时与用户打断后的自动重采样（`Interrupted by user input. Here is the fresh screen.`）。

### Milestone 4：语音全双工与自托管极速引擎（进阶）

- 加入麦克风流式语音输入（按住说话，松开即发，或全双工实时打断）。
- 切换/对接支持热 KV Cache + 推测解码的专用 VLM 推理后端，冲击 **150~250 ms** 级原生 Skydive 体感。
