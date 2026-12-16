# OpenAI Skydive 低延迟模型交互与 Computer Use 架构分析

> 分析对象：`~/.codex/skydive/Skydive.app`（`com.openai.sky.dive`，Build `26.1213.1002518`，Commit `8669f6d18f21afd95f8c96c3555a3cce6f89c687`）
> 对比对象：`~/.codex/computer-use/Codex Computer Use.app`（`com.openai.sky.CUAService`，同版本 Build `26.1213.1002518`）
> 延伸专项：[skydive-inference-speed-analysis.md](./skydive-inference-speed-analysis.md)（云端推理引擎极低延迟原理深度拆解）

---

## 1. 核心结论：为什么 Skydive 能做到极速响应？

传统桌面 Agent（包括 OpenAI 同一版本中附带的 `Codex Computer Use.app`）大多遵循 **“按需截屏 + 抓取 AX 树 → HTTP/WebSocket 上传 → 等待整段 JSON Tool Call → 经由 MCP/IPC 转发到执行进程 → 模拟操作 → 等待画面稳定再截屏”** 的串行回合制架构，每一轮动辄数秒。

**Skydive 彻底抛弃了这个范式**，它是一个**进程内一体化的全双工 WebRTC 实时音视频 + 流式动作闭环系统**：

| 维度 | 传统 CUA（如 `Codex Computer Use.app`） | OpenAI `Skydive.app` |
| --- | --- | --- |
| **视觉输入** | 每轮按需截屏（PNG/JPEG）+ 全量/增量 AX 树 | `ScreenCaptureKit` → `VideoToolbox` 硬件编码 **H.264 连续视频流**（WebRTC 持续推流），AX 树仅按需 `inspect` |
| **通信传输** | HTTP/SSE 或 WebSocket + 本地 Unix Socket/XPC + MCP | **LiveKit WebRTC**（音视频 RTP + DataChannel `skydive_v1_event`），直连 `https+skydive-v1://chatgpt.com/realtime/sd` |
| **建连开销** | 每次任务临时建连、完整 TLS/WS/SDP 握手 | **后台预留连接（`rtc_reservation`）** + **DTLS 1.3 + DTLS-in-STUN + SCTP SNAP（0-RTT DataChannel）** + 编码器预热 |
| **动作下发与执行** | 等待完整 Tool Call JSON 生成后经 IPC 转发执行 | **流式增量命令（`begin -> delta -> ready`）** + **Instant Typing** 边生成边敲字 + **进程内直接注入**（零 IPC 跳数） |
| **输入速度** | 通常带固定动画/等待间隔 | 文本按键默认间隔 **0.25 ms**（可设 0），支持 `fast` 瞬移、`collapseSleep`、`IOHIDPostEvent` 指针锁定 |
| **人机并发** | 容易抢鼠标/抢焦点，冲突后易错点 | **双光标 / 虚拟输入路由 + 物理输入静默退让 + `computer.input.nack` 帧同步重决策 + Secure Input 焦点借用** |

---

## 2. 整体系统架构与模块划分

通过解析 Mach-O `__swift5_types`、`__swift5_fieldmd` 和动态符号表，可以还原出 Skydive 的核心模块与数据流：

```mermaid
flowchart LR
    subgraph LocalMac["Skydive.app (单进程一体化，arm64 原生 Swift/SwiftUI)"]
        SC["DesktopCapture / DesktopVideo\nScreenCaptureKit + VideoToolbox H.264\n(PreparedScreenEncoder + SEI NTP)"]
        DA["DesktopAudio / DirectAudioDevice\n48kHz Stereo PCM -> Opus"]
        TP["SkydiveTransceiver / TransceiverPeer\nLiveKitWebRTC + WebRTCReservation\n(DTLS1.3 + IceHandshakeDtls + SCTP SNAP)"]
        Q["SkydiveAppSession / AppEventQueues\n流式解码 begin/delta/ready\nFrameFence + AVASTiming"]
        DC["DesktopControl / DesktopInput\nLocalCommandExecutor\nCGEvent + IOHIDMouse + SymbolicHotKey"]
        AX["AccessibilitySupport + ComputerUseCore\n按需 inspect + UIElementTreeTransaction"]
        VI["VirtualInput + PhysicalInputMonitor\nSharedControlCursors + SecureInputFocus\nUserInputInterruption (EventTap)"]
    end

    subgraph Cloud["OpenAI Realtime Transceiver (TC)"]
        SIG["https+skydive-v1://chatgpt.com/realtime/sd\nSignaling / Reserved Offer / Primary Dot"]
        ENG["Skydive Inference Engine\nVideo-Native Omni Model\nSpeculative Decoding + Guardian Safety"]
    end

    SC -->|"H.264 Annex-B + SEI(capture_ntp_ms)"| TP
    DA -->|"Opus Audio (48kHz)"| TP
    TP <-->|"WebRTC RTP (Video/Audio) + DataChannel (skydive_v1_event)"| SIG
    SIG <--> ENG
    TP -->|"computer.commands / delta / ready"| Q
    Q -->|"进程内直调"| DC
    Q -.->|"仅收到 inspect 指令时"| AX
    DC -->|"command_result / computer.input.nack"| TP
    VI -->|"冲突检测/抢占释放/焦点路由"| DC
```

### 同体系其他进程的分工
1. **`SkydiveHelper.app`（内置 LaunchAgent，249 KB）**：不是 CUA 执行服务，只负责常驻全局快捷键（`CarbonHotKey`、借用 macOS Spotlight / 切换输入法快捷键、检测 Raycast / Claude Desktop 快捷键冲突）以及秒级唤醒 `Skydive.app`。
2. **`Codex Computer Use.app`（`SkyComputerUseService`，与 Skydive 同为 `26.1213.1002518` 构建）**：面向 Codex / ChatGPT 对话式 Agent 的独立后台服务，包含 `MCP`（314 types）、`ComputerUse`（374 types）、`Appshot`、`MessagesCore`/`CalendarCore`/`ContactsCore`，通过 `com.openai.sky.computer-use-json-rpc-socket` 与 Codex 通信。**Skydive 本身不依赖它**，仅与它共享了 `AccessibilitySupport`、`ComputerUseCore`、`SkyPermissions` 等底层 Swift 包。

---

## 3. 模型交互与低延迟设计深度解析

### 3.1 零冷启动建连：WebRTC 预留票据 + 0-RTT/1-RTT 协议栈

1. **连接预留机制（`WebRTCReservation` & `ReservedOffer`）**
   - 客户端维护本地 SQLite 表 `rtc_reservation (singleton, id, pid, encrypted)`，在空闲/准备阶段就提前与 Transceiver 协商并缓存加密票据：
     `ReservedOffer.Ticket { sdp, key, cert, answer, sessionID, expiry, dotID, historyID, digest }`。
   - 用户按下快捷键提交请求时，直接复用缓存的远端 SDP Answer 和 DTLS 密钥对（日志：`"Used the reserved WebRTC answer."`），**直接砍掉整次 HTTP 信令 Offer/Answer RTT**；仅当预留被拒或过期（`OpenAI-Cache-Expires-At` / STUN 错误）时才回退到常规建连。
   - 配合 `keepSessionWhenComposerHidden`，隐藏悬浮窗后仍可保持热连接。

2. **激进的 WebRTC Field Trials 调优**
   二进制中直接硬编码了如下 WebRTC 实验开关：
   ```text
   WebRTC-ForceDtls13/Enabled/
   WebRTC-Sctp-Snap/Enabled/
   WebRTC-IceHandshakeDtls/Enabled/
   WebRTC-ProbingScreenshareBwe/2.0,2875,80,40,-60,3/
   WebRTC-Pacer-PadInSilence/Enabled/
   WebRTC-Bwe-ProbingBehavior/min_packet_size:0/
   ```
   - **`ForceDtls13`**：强制 DTLS 1.3，减少握手往返。
   - **`IceHandshakeDtls`（DTLS-in-STUN）**：将 DTLS 握手报文捎带在 ICE/STUN 连通性检测包里，把原本串行的 `ICE -> DTLS` 压缩成几乎 1 RTT。
   - **`Sctp-Snap`（SCTP Negotiation Acceleration Protocol）**：将 SCTP 建连参数直接放进 SDP，省略 SCTP 4 次握手，让承载控制指令的 **DataChannel 实现 0-RTT 建连**。
   - **`ProbingScreenshareBwe` + `Pacer-PadInSilence` + `min_packet_size:0`**：针对桌面屏幕共享的带宽探测与静默期填充，确保连上后瞬间探测出高可用带宽，避免首帧被默认保守码率卡死或糊成马赛克。

### 3.2 视频驱动的模型输入：硬编预热 + SEI 帧级时间戳闭环

1. **硬件编码器预热（`PreparedScreenEncoder` / `ExternalScreenEncoder` / `WarmupPicture`）**
   - `DesktopVideo.PictureMode` 包含 `{ live, warmupIdle, warmupRequested, warmupEncoding, warmupSent }`。
   - 在用户刚唤起输入面板（还没点发送）时，就会在专用队列 `Skydive.PrepareH264` 上调用 `VTCompressionSessionPrepareToEncodeFrames` 并编码预热帧（`resetModelStream(warmupPicture:)`），避免第一帧卡在 Apple Silicon 硬件编码器初始化上。
   - 编码属性配置了 `kVTCompressionPropertyKey_RealTime`、`AllowFrameReordering`（关闭 B 帧重排以消除编码缓冲延迟）、`MaximumRealTimeFrameRate`、`MaxKeyFrameInterval`。

2. **自定义外部视频编码器与 SEI 时间戳注入**
   - 通过 `ExternalScreenEncoderFactory` / `ExternalScreenEncoder` 接管 `LiveKitWebRTC` 的 `LKRTCVideoEncoderH264`，将每一帧打包为 `ExternalScreenFrame { pixels, sei, forceKeyFrame, displayGeneration, onEncoded }`。
   - 每帧的 **H.264 Annex-B** 码流中直接写入 **SEI（Supplemental Enhancement Information）** 元数据，携带客户端精确的采集 NTP 时间戳（`input_video_capture_ntp_ms`）与 `displayGeneration`（防切屏/旧画面错点）。
   - 云端模型在消费该视频帧并下发动作时，把对应的 `input_video_capture_ntp_ms` 回传给客户端；客户端的 `AVASTiming` 与 `DisplayFrameFence` 借此完成：
     - **全链路延迟剖析**：`videoQueueToSend` → `sendToFirstToken` → `inputPreparation` → `waitToInject` → `firstToken` → `betweenTokens` → `captureToReady` → `readyToStart` → `execution`。
     - **过时帧保护（`client_action_freshness` / `StaleDisplayInput`）**：如果指令基于用户打断或切屏之前的旧帧生成，客户端可直接拦截或要求新画面。

3. **模型背压与画质动态适配**
   - 具备实时背压保护（`"The model has fallen too far behind the video"`, `"Remote video exceeded the model queue"`, `"Local video encoding cannot keep up"`）和基于 `ModelVideoCadence { interval, earlyAllowance, nextTime }` 的节流发帧。
   - 多显示器场景下通过 `MultiDisplayComposition` + `ThumbnailBatch` 将主屏与副屏缩略图合成到同一帧画面中，模型点击缩略图即可“偷看/切换”显示器（`displaySwitch` + `DisplayFrameFence`），无需反复中断流。

### 3.3 流式指令解码、边吐边执行与推测解码

1. **DataChannel 协议（`skydive_v1_event`，单条上限 64 KiB）**
   - 核心下行事件（`SkydiveAppEvent`）：`session.created`、`computer.commands`、`computer.label.updated`、`computer.safety.started` / `finished`、`computer.inspect.started`、`frameTelemetry`、`memoryUpdate` / `Chunk`、`attachmentRequest` / `Chunk`、`error`、`closed`。
   - 核心上行事件：`input.text.append`、`computer.command.results`、`computer.input.nack`、`tool.result.submit`、`telemetry.report`、`annotations.clear`、`{"type":"audio_clear"}`。

2. **增量流式命令（`SkydiveAppEvent.Update`）与 `skydive-instant-typing`**
   - 每条命令支持 4 个增量阶段：`Update.Operation { begin, delta, ready, cancelled }`，包含字段 `beginsTyping`、`append`、`preview`、`inkPreview`、`points`。
   - 当模型开始生成 `text` 命令时，客户端不必等整句话吐完，收到 `begin` / `delta` (`append`) 就立刻往目标应用流式输入字符；绘图标注（`ink`）同样在收到前几个坐标点时就启动 `InkMotion` 实时绘制。这把**模型解码延迟与本地执行延迟彻底流水线化（Pipelining）**。

3. **后端推理优化痕迹**
   - `EngineStatistics.Snapshot` 包含 `proposals`、`extraAccepted`、`speculativeMilliseconds`、`timedProposals`、`observedSpeculation`、`timedTokens`，明确表明云端推理引擎使用了 **Speculative Decoding（推测解码）** 来加速高频动作 token 序列生成。
   - 客户端同时支持 `ModelSpeed`（`supports_model_speed`）与 9 档 `ReasoningEffort`（`none`, `xlow`, `low`, `medium`, `high`, `xhigh`, `twoXHigh`, `threeXHigh`, `max`），低延迟交互可直接关闭或压低推理预算。
   - `SkydiveAppBootstrap` 支持在建连时携带 `TaskStateCheckpoint`（`revision`, `lastUpdateID`）与加密历史分页（`HistoryPageRequest`），实现秒级会话恢复与状态增量同步。

---

## 4. Computer Use 执行管线与人机协同机制

### 4.1 视觉为主、AX 树按需（On-Demand `inspect`）

- 尽管 Skydive 内置了完整的 `AccessibilitySupport`（99 types）与 `ComputerUseCore`（45 types）——包括：
  - `AXEnablementAssertion`（自动对 Electron / Chromium 应用设置 `AXManualAccessibility` / `EnhancedUserInterface`）
  - `UIElementTreeTransaction`（批量拉取属性 `AXUIElementCopyMultipleAttributeValues`）
  - `UIElementRenderDifference`（渲染树结构化 Diff）
  - 9 种树裁剪与压缩变换（`pruneNonDescriptiveSubtrees`、`flattenRedundantHierarchy`、`mergeTextOnlySiblings`、`UIElementURLShortener` 等）
- 但在常规动作循环中，**Skydive 并不会每一步都抓 AX 树**！模型直接根据视频流坐标输出动作原语；只有当模型主动发出无参指令 **`inspect`** 时，才触发 `SkydiveAppSession.Inspection`，采集当前窗口的结构化 UI 树返回给模型。这既保住了复杂文本/微弱控件的精确读取能力，又彻底避免了每步数百毫秒的 AX IPC 阻塞。

### 4.2 进程内原语执行与超低延迟输入

模型动作空间（`SkydiveAppEvent.Command.Kind`）高度原语化且紧凑，支持单批次（`batch_seq`）连续下发：
- **指针与键盘**：`move`（绝对/相对）、`click`、`drag`、`scroll`、`press`、`hold`、`release`、`hotkey`、`text`、`angle`
- **时序与控制**：`sleep`、`wait`（带时间戳）、`stop`、`hangup`、`confirm` / `confirm.cancel`、`inspect`
- **任务与画布标注**：`task.activate/dismiss/finish`、`box`、`fill`、`rect`、`line`、`platter`、`circle`、`arc`、`polyline`、`label`、`canvas`、`canvas.list`、`ink`、`clearAnnotations`

底层执行优化细节（`DesktopInput` / `LocalCommandExecutor`）：
- **零 IPC 转发**：指令从 DataChannel 解码后直接进入 `AppEventQueues` → `DesktopInput` 串行/流水线执行。
- **0.25 ms 文本键入**：使用 `TISCopyCurrentKeyboardLayoutInputSource` + `CGEventCreateKeyboardEvent` + `CGEventKeyboardSetUnicodeString`，每键延迟 `skydive.textEventMilliseconds` 默认仅 **0.25 ms**（可设为 `0`）；搭配 `PeriodSubstitutionGuard` 临时关闭 macOS 的双空格转句号。
- **四套鼠标移动后端**：`RelativeMouseMethod { cgEvent, cgEventPointerLock, ioHIDPostEvent, ioHIDManager }`。普通模式用 `CGEvent` + `CGWarpMouseCursorPosition`；遇到指针锁定/游戏/3D 场景，直接调用 `IOHIDPostEvent` 并读取系统鼠标加速模型（`IOHIDParametricAcceleration` / `IOHIDTableAcceleration` / `IOHIDSimpleAccelerator`）反算精确位移！
- **光标速度与等待折叠**：`CursorSpeed` 支持 `deliberate` / `balanced` / `fast`（`fast` 瞬移无动画；普通模式使用以 600pt 为基准的对数时间插值），并支持 `collapseSleep` 压缩多余等待。
- **系统符号热键直派**：通过 `CopySymbolicHotKeys` 直接读取 34 种 macOS 系统快捷键（Spotlight、Mission Control、左右切换 Space、截屏、VoiceOver、切输入法等）一键触发。

### 4.3 人机协同（Shared Control）与防冲突设计

Skydive 允许用户在模型工作时继续使用电脑或随时插手，这依赖四层协同保护：
1. **双光标与点击穿透（`SharedControlCursors` + `PointerPassthrough` + `SystemCursor`）**
   - Skydive 自己的悬浮面板与批注层支持动态点击穿透（`PointerPassthrough`），并且通过 `ScreenCaptureKit` 的 `SCContentFilter` 排除自身 UI 避免模型看到悬浮窗造成误点。
   - 支持多种光标模式（`CursorTreatment { system, black, cua, clickEffects, skydive }`）：既可以让模型接管系统光标，也可以把用户系统指针停在原地、由独立视觉光标（`BlossomCursor` / `SkydiveCursorView`）执行操作；内部通过 `SoftLink`（按 SipHash 匹配 Mach-O `__LINKEDIT` 解析 `SkyLight` / `CoreGraphics` / `CoreProcessServices` 私有符号）控制后台光标隐藏与窗口属性。
2. **物理输入监听与静默退让（`PhysicalInputMonitor` + `UserInputInterruption`）**
   - 用系统级 `EventTap` 持续监测用户的物理鼠标和键盘输入，并维护三个退让窗口：`pointerQuietPeriodMilliseconds`、`keyboardQuietPeriodMilliseconds`、`clickQuietPeriodMilliseconds`。
   - 一旦检测到用户抢占输入，立即：
     1. 释放模型按住的所有修饰键/按键/鼠标键（`DesktopInput.HeldInputRelease`）
     2. 中止当前命令批次剩余部分
     3. 向云端发送 `computer.input.nack` 并置位 `needsUserPicture`，等用户停手后强制等一帧新画面到达再让模型基于新状态继续。
3. **焦点路由与 Secure Input 借用（`VirtualInput` + `VirtualInputRouter` + `SecureInputFocus` + `SystemFocusStealPreventer`）**
   - 用户可以一边在 Skydive Composer 里打字“转向（Steering）”一边让模型继续点别的 App，无需切窗口抢焦点。
   - 借助 `BorrowedFocusNotifications`（监控 `kCPSNotifyKeyFocusTaken` / `kCPSNotifyKeyFocusReturned` / `kCPSNotifyLostKeyFocus`）和 `SystemFocusStealPreventer`，在遇到密码框（Secure Input）或 ViewBridge 辅助进程抢焦点时安全借用并归还键盘焦点。
4. **安全审批与确认（`Guardian` + `ClickPacing`）**
   - 敏感动作触发云端安全检查（`computer.safety.started` → `finished`，统计 `GuardianWait` 耗时）；若需人工确认，通过 `ClickPacing.Review` / `GuardianCard` 暂停等待用户确认或取消（`confirm` / `confirm.cancel`）。

---

## 5. 给自研项目（如 Open Skydive）的可借鉴架构建议

如果希望在自研实现中复现接近 Skydive 的响应速度，按收益从高到低排序：
1. **用持久化实时视频流替代“截屏-上传”**：基于 `ScreenCaptureKit` + `VideoToolbox`（关闭 B 帧、RealTime 模式）+ WebRTC（或低延迟全双工通道）持续推流，并在首帧前做好编码器预热；如果接入的是非视频原生多模态模型，至少应保持长驻 `SCStream` 帧缓存，做到触发时 **0 ms 截屏读取** + 增量差异帧过滤。
2. **连接预热与保活**：在用户唤起快捷键（甚至 App 空闲）时提前建立并保活模型连接（WebRTC Reservation / 预建 WebSocket + TLS 复用），把建连耗时移出用户感知路径。
3. **视觉优先 + 按需 AX**：不要每步全量抓取 Accessibility Tree；仅在定位失败或需要读取长文本/精确控件状态时按需调用。
4. **流式命令解析 + 进程内直执行**：取消本地多余的 MCP/HTTP 中转层，直接把文本输入（`delta`/`append`）和批量动作流式送入 `DesktopInput`，并将按键间隔压到亚毫秒级。
5. **帧代际校验 + 物理输入退让（`EventTap`）**：给每帧打上单调序号/时间戳，在用户动鼠标或键盘时立刻释放按住的键并取消过时批次，这是高速自动操作不至于“失控乱点”的关键保障。
