# OpenAI Skydive 模型推理本身为什么能做到极低延迟？

> 补充专项报告，配合 [skydive-architecture-analysis.md](./skydive-architecture-analysis.md) 阅读。
> 本文严格区分 **二进制/本机配置直接实证** 与 **基于实证的推理系统机理推论**。

---

## 一、核心结论

Skydive 响应快，不只是因为客户端用了 WebRTC 和零 IPC 注入，更关键的是**云端模型推理本身被彻底改造成了“流式有状态实时引擎”**。从二进制中提取的推理引擎遥测字段（`FrameTelemetry` / `AVASTiming` / `SkydiveSessionUsage`）与本机 Statsig 配置，指向 **五大推理侧核心加速机制**：

1. **有状态常驻 KV Cache + 帧级热注入（Frame Injection）**：不再每次发无状态 API 请求，GPU 上的推理会话原地轮询新视频帧并直接把视觉 Embedding 注入现有 KV Cache。
2. **原生 Speculative Decoding（推测解码）**：针对低熵、高结构化的 GUI 动作序列，单步前向即可接受多个额外 Token，大幅拉高解码速率。
3. **输入/输出 Token 双端极致瘦身**：输入端平时不带 AX 树且动态控分辨率 + 自动 Compaction 控上下文长度；输出端放弃 JSON Tool Call 改用纯文本行式微 DSL（每次点击仅 ~4–6 tokens），并支持关闭思考链（`ReasoningEffort = none/xlow`）。
4. **首 Token 即执行的流水线重叠（Pipelining）**：通过 `begin -> delta -> ready` 流式命令与 `skydive-instant-typing`，把模型 Decode 时间隐藏在本地打字/绘图执行过程中。
5. **专用低延迟路由（`PrimaryDots` / `ModelSpeed`）+ 低开销旁路安全审核（`confession` 模式）**：常规操作零串行大模型安全拦截。

---

## 二、证据链与逐项深度拆解

### 1. 常驻 KV Cache + 帧级热注入（消灭无状态请求调度与重复 Prefill）

#### 二进制直接证据
在 `Skydive` 主程序 `__TEXT,__cstring` 与 `AVASTiming` / `SkydiveAppEvent.FrameTelemetry` 中，服务端推理引擎（`engine`）按帧向客户端回传了极其细粒度的内部时间轴字段：

```text
input_frame_received_ts        # 推理服务收到解码后的视频帧
input_frame_enqueued_ts        # 进入引擎输入帧队列
input_prepare_ms               # 视觉前端将画面编码为 n_input_embeddings 的耗时
polling_for_input_frame_ms     # 引擎解码循环等待/轮询新帧的耗时
wait_to_inject_ms              # 帧就绪到被注入推理序列的等待耗时
input_frame_injected_ts        # 视觉 Embedding 被正式注入当前会话推理序列的时刻
engine_first_token_received_ts # 注入后吐出第一个 Token 的时刻 (Engine TTFT)
first_token_timestamp_us       # 首 Token 微秒时间戳
time_to_decode_ms              # 本帧响应的 Decode 耗时
injected_to_completed_ms       # 从帧注入到本帧推理完成的总耗时
received_to_completed_ms       # 从收帧到完成的总耗时
frame_completed_ts             # 本帧完成时间戳
n_input_embeddings             # 本帧注入模型的视觉 Embedding 数量
```

对应客户端 `AVASTiming.Stage` 将全链路拆解为 12 个阶段：
`videoQueueToSend` → `sendToFirstToken` → **`inputPreparation`** → **`waitToInject`** → **`firstToken`** → **`betweenTokens`** → `captureToReady` → `readyToStart` → `execution`（以及 `submitToAccepted`、`acceptedToReady`、`submitToReady`）。

#### 机理分析
- **传统多模态 Agent 的瓶颈**：每轮操作结束后发起一次新的 HTTP/WS 请求，要经历网关鉴权、负载均衡路由、Worker 调度排队、整段历史重新 tokenize/查 Prefix Cache、重新解析上千 Token 的 JSON Tool Schema，哪怕命中 Prefix Cache，TTFT 通常也在 300ms~1500ms。
- **Skydive 的做法**：
  - 通过 `https://chatgpt.com/backend-api/tbo/primary` 与 `PrimaryDots`（本机缓存 `selection.json` 中绑定 `aeonId`）建立**有状态会话亲和性**，推理引擎为该连接在 GPU 显存中**持续保活 KV Cache**。
  - 从 `polling_for_input_frame_ms` 和 `input_frame_injected_ts` 可以清晰看出：推理循环在会话期间**持续挂载待命**，新帧到达后只需跑一次轻量的视觉 Encoder 生成 `n_input_embeddings`，然后**直接热注入（Inject）进热 KV Cache 做极短的增量 Prefill**，几乎把“请求调度 + 全量 Prefill”开销压到了趋近于零。

---

### 2. 推理引擎原生启用 Speculative Decoding（推测解码）

#### 二进制直接证据
在 `SkydiveAnalytics` 的 Protobuf 埋点结构 `AnalyticsEvents_V1_SkydiveSessionUsage` 与 `EngineStatistics.Snapshot` 中，明确记录了推理侧的推测解码核心指标：

- `speculation_step_count`（`EngineStatistics`: `proposals`, `timedProposals`, `speculativeMilliseconds`, `observedSpeculation`）
- `extra_accepted_token_count`（`EngineStatistics`: `extraAccepted`, `timedTokens`, `decodeMilliseconds`）

#### 机理分析
- 通用闲聊/创意写作中，Token 分布熵较高，推测解码的加速比通常在 1.5x~2x。
- 但在 **Skydive 的桌面控制场景**，模型输出是高度固定格式的动作原语序列（如 `move 420,310\nclick\ntext ...`、`press return`、固定换行和语法关键字），局部条件熵极低。
- 在这种低熵动作 DSL 上，推测解码（Draft Model / Multi-Token Prediction / Eagle 类方案）的 `extra_accepted_token_count / speculation_step_count` 极高，单次目标模型验证就能吞下多个动作 Token，把有效 Decode 吞吐成倍放大。

---

### 3. Token 预算双端极致压缩（Prefill 极短 + Decode 极少）

大模型的单轮推理耗时从数学上由 `T_prefill(N_in) + N_out × T_token` 决定。Skydive 在 `N_in` 和 `N_out` 两端都做了激进裁剪：

#### A. 输入端（`N_in`）压缩
1. **去掉常规 AX 树注入**：日常循环只送连续视频流，不附带每次动辄 5,000~30,000 tokens 的 Accessibility Tree / DOM；仅模型显式调用无参 `inspect` 时才抓一次。
2. **严格受控的视觉 Token 预算（`n_input_embeddings`）**：
   - 二进制提示明确存在硬性模型视频预算约束：`"Choose a remote video scale of at least 64 px that fits the model's video budget."`
   - 通过 `DesktopScale { division, powerOfTwo, videoLines }` + `ModelVideoCadence { interval, earlyAllowance, nextTime }` 动态限制送入模型的分辨率与发帧节奏（本机 Statsig 配置 `fps` 上限为 `30`，实际按需向模型采样/注入关键变化帧）。
   - 多显示器也不发送多张大图，而是由 `MultiDisplayComposition` 拼成“主视图 + 缩略图”的单一画布。
3. **极简文本帧头**：每帧附带上下文仅含极短元数据（如 `Frame time: {frame_time}`、`Confirmed commands: {recent_commands}`）。
4. **主动上下文压缩（Compaction / Context Reset）**：
   - 配置项包含 `skydive.contextWindow`、`skydive.contextResetPercent`，统计指标包含 `compactionCount`、`contextPosition`。
   - 在长任务导致 KV Cache 膨胀、Attention 访存带宽拖慢每个 Token 耗时之前，主动触发 Compaction 将历史沉淀为紧凑的 `TaskStateSnapshot` / 笔记文件，让 Attention 始终维持在短上下文高速区间。

#### B. 输出端（`N_out`）压缩
1. **抛弃 JSON Tool Call，采用纯文本行式微 DSL**：
   - 二进制中的系统指令片段明确写道：
     - `"Start each command on its own line. release takes no arguments and clears all holds."`
     - `"For a straight drag, hold the mouse button, send one timed move to the destination such as move X,Y, then release."`
     - `"Use scrollDY or scrollDY,DX with integer pixels."`
   - **Token 数量对比**：
     - 传统 JSON Tool Call 一次点击：`{"tool_calls":[{"id":"call_...","type":"function","function":{"name":"click","arguments":"{\"x\":420,\"y\":310,\"button\":\"left\"}"}}]}` ≈ **35~55 tokens**
     - Skydive 行式微 DSL 一次点击：`move 420,310\nclick` ≈ **4~6 tokens**
     - **仅语法瘦身一项，就把每步动作的输出 Token 数砍掉了 85% 以上！**
2. **可关闭/极低思考链（Reasoning Effort）**：
   - 协议定义了 9 档 `ReasoningEffort { none, xlow, low, medium, high, xhigh, twoXHigh, threeXHigh, max }`，并单独统计 `reasoning_tokens`。
   - 普通 GUI 交互（如“打开浏览器”“点击搜索框”）可将思考预算压到 `none` 或 `xlow`，直接跳过几十到几百个思维链 Token，首 Token 就是动作指令。
3. **单次推理输出多动作批次（Command Batching）**：
   - 通过 `batch_seq` 一次下发多条连续动作（例如移动 → 点击 → 输入文字 → 回车），把原本需要 3~4 轮 `视觉输入 → 模型推理` 的交互合并为 1 轮完成。

---

### 4. 首 Token 即动作：把 Decode 耗时藏进执行流水线

- 传统架构必须等模型生成完整个 Tool Call 结束符（EOS / JSON `}`）后，客户端才开始执行，用户感知延迟 = `网络 + TTFT + 完整 Decode + 执行`。
- Skydive 通过 `SkydiveAppEvent.Update { op: begin | delta | ready | cancelled, beginsTyping, append, inkPreview }` + `skydive-instant-typing`：
  - 收到文本命令的第一个 `delta` 就立即向目标 App 敲字；收到批注前几个点就开始光栅渲染。
  - 用户体感的首动作响应时间（`submitToFirstActionMs` / `captureToReady`）几乎压缩到了 **`视频注入增量 Prefill + Engine TTFT + 半个 WebRTC RTT`**，后续 Decode 时间与本地执行完全重叠。

---

### 5. 专用低延迟模型后端与轻量化安全护栏

#### 二进制与本机 Statsig 证据
- **模型速度档位与专用路由**：客户端支持 `supports_model_speed`（`ModelSpeedOptions`）与独立的 `PrimaryDots`（`https://chatgpt.com/backend-api/tbo/primary`）后端发现机制，并单独上报 `SkydiveSessionBackend { driver, transceiverNative, transceiverApp }`。
- **旁路阈值式安全审核**：本机 Statsig 动态配置直接显示：
  ```json
  {
    "mode": "confession",
    "thresholds": {
      "guardian_external:deny": 0.2308
    }
  }
  ```
  配合事件 `computer.safety.started` / `computer.safety.finished` 及客户端等待统计 `GuardianWait { check_id, client_wait_ms }`：
  - 说明安全评估以极低开销的分类/自白模式（`confession` + 概率阈值 `0.2308`）旁路运行，普通低风险动作零阻塞直接执行，只有触发高风险阈值时才进入 `GuardianWait` 或弹出确认卡片。

---

## 三、端到端耗时拆解对比（直观理解“为什么快一个数量级”）

| 阶段 | 传统截图 + JSON Tool Call CUA | Skydive 实时视频流 + 热注入引擎 |
| --- | --- | --- |
| 建连与认证 | 100–400 ms | **~0 ms**（`rtc_reservation` 预留 + 0-RTT SCTP SNAP + 长连接保活） |
| 画面采集与编码 | 150–400 ms（截 PNG + 缩放 + Base64） | **~5–15 ms**（持续 `SCStream` + 预热 `VideoToolbox` H.264 硬编） |
| AX 树采集 | 100–800 ms（每步抓取） | **0 ms**（视觉优先，仅显式 `inspect` 时触发） |
| 网络传输 | 100–300 ms（HTTP 上传大图） | **~15–40 ms**（WebRTC UDP 增量 P 帧，仅几 KB~几十 KB） |
| 服务端排队 + Prefill | 300–1200 ms（无状态调度 + 重 Prefill） | **极短（数十 ms 级）**（GPU 常驻 KV Cache + 单帧 `n_input_embeddings` 热注入） |
| 模型 Decode 输出 | 300–1500 ms（长 Reasoning + 50 tokens JSON） | **极短（数十 ms 级）**（`none/xlow` 思考 + ~5 tokens 微 DSL + **Speculative Decoding**） |
| 等待完整响应 + 执行 | 100–400 ms（等完整 JSON + MCP IPC + 慢速输入） | **流式重叠**（`delta` 边吐边敲 + 进程内直调 + 0.25 ms 键入） |
| **单步闭环体感总延迟** | **通常 1.5s – 5s+** | **百毫秒级（接近人类实时反应）** |

---

## 四、给自研系统（基于公开模型 API）的现实启示

在没有 OpenAI 自家“GPU 常驻 KV Cache 帧热注入 + 专用推测解码模型”的外部条件下，自研项目（如 `open-skydive`）仍然可以通过复刻其中 **客户端与协议层可直接落地的 6 项设计** 砍掉 70%+ 延迟：

1. **放弃冗长 JSON Tool Calling，改用极简行式文本微 DSL**（将单次动作输出从 ~45 tokens 降到 ~5 tokens，立竿见影降低 5x+ Decode 耗时）。
2. **启用流式解析与 Instant Typing + 单轮多动作 Batch**：模型刚吐出一行完整命令（或 `text` 的前几个字符）就立刻本地执行，不等 `finish_reason`。
3. **默认 `reasoning_effort = none / minimal` 走快模型路由**：简单定位点击不走慢速深度思考，仅在复杂规划或连续失败时切高推理档位。
4. **视觉优先 + 按需 AX 树 + 严格控制截图分辨率与历史滑窗（Compaction）**：保持常驻 `SCStream` 内存最新帧，压缩到够看清文字的最小分辨率（如 720p~1080p 逻辑缩放 + 低延迟 JPEG/WebP），只保留最近 N 帧图片在上下文里，避免历史旧图拖垮 Prefill。
5. **常驻 WebSocket / Realtime 预热连接**：在快捷键呼出时就建立并复用长连接，绝不每次操作重建 TLS/WS。
6. **进程内直调 `CGEvent` + 0.25ms 键入 + `EventTap` 物理打断**：消除所有本地进程间中转和人为等待时间。
