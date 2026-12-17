# 🪂 SlimSkydive

**SlimSkydive** 是一个受 OpenAI `Skydive.app` 启发的**纯原生 macOS 极速桌面操控智能体（Low-Latency Native Computer Use Agent）**，基于 **Swift 6 + ScreenCaptureKit + CoreGraphics + Accessibility + CoreAudio** 构建。原生宿主无第三方 Swift 包依赖，选用本地语音输入时会启动独立的 sherpa-onnx 推理进程。

它致力于解决传统桌面 Agent “截屏慢、JSON Tool Call 冗长、抢夺用户真实鼠标、弹窗抢焦点、语音对话打断音乐”的痛点，在公开多模态 API 之上探索逼近原生级的**流式桌面交互与全双工「只听不说」语音操控体验**。

---

首次安装想用本地语音输入？请先按下文下载模型并开启麦克风监听。[启用本地 ASR](#local-asr)

## ✨ 核心特性

- **屏幕帧缓存与坐标网格**：后台使用 10fps `SCStream` 缓存画面，并用 `SCContentFilter` 排除自身窗口。发送给模型的 JPEG 在归一化坐标 100 至 900 处绘制 9 条竖线和 9 条横线，底边标 X、右边标 Y。
- **🎯 视觉 + 无障碍树（AX）混合精准定位**：在每轮 `48ms` 预算内提取前台目标窗口的交互控件精确中心坐标，自动过滤全屏浏览器伴生窄条工具栏（`NSToolbarFullScreenWindow`），支持三屏异构负坐标映射。
- **⌨️ 流式微 DSL + Instant Typing（边生成边执行）**：摒弃 JSON Function Calling，模型每吐出一行 `\n` 立即执行点击/快捷键；遇到 `text ` 前缀按字符流实时敲入目标窗口（`0.4ms` Unicode 直输）。
- **🏎️ `<5ms` 本地零大模型反射路由**：对“往下滑”、“刷新一下”、“新建标签页”、“打开某 App”等高频单意图原子指令直接本地短路执行，跳过网络往返。
- **🖱️ 非抢占式青色虚拟光标 + 批级焦点借还**：全屏透明点击穿透层渲染独立 AI 虚拟光标与点击波纹；解除 macOS 默认 `250ms` 鼠标硬件冻结，在点击+输入批次内稳住跨屏焦点并在结束瞬间毫秒级归还真人鼠标位置。
- **🎙️ 全双工「只听不说」静默语音操控**：按 `⌥V` 开启纯麦克风流式监听（绝不占用扬声器、不打断后台音乐），支持实时上屏、外语歌词幻觉过滤、**任务执行中途插话改向（Live Steering）** 与语音急停（说“停一下”立断）。
- **🪟 `.nonactivatingPanel` 零焦点干扰悬浮窗**：按 `⌥Space` 随时呼出毛玻璃输入框，不打断当前全屏 Chrome / Safari / 编辑器焦点；内置一键模型切换（`⚡极速` / `🚀直连` / `🧠深度`）与可点击链接的多行结果卡片。

---

## 📂 仓库目录结构

```text
.
├── Package.swift                      # Swift 6.0 Package 清单（零外部依赖）
├── .env.example                       # 环境变量配置模板（Google 官方直连 / OpenAI 兼容接口）
├── Sources/
│   ├── OpenSkydiveCore/               # 核心引擎库（可独立单元测试）
│   │   ├── AgentSession.swift         # 多步感知-推理-执行主循环、多轮记忆与防死循环
│   │   ├── ScreenStream.swift         # 常驻 SCStream 屏幕流与轻量刻度 JPEG 编码
│   │   ├── CoordinateMapper.swift     # 0..1000 归一化坐标 <-> 多显示器 Quartz 坐标映射
│   │   ├── AccessibilityInspector.swift # AXUIElement 控件提取、全屏主窗识别与跨屏聚焦
│   │   ├── LocalReflexRouter.swift    # <5ms 本地原子动作反射路由
│   │   ├── MicroDSL.swift             # 行级/字符级流式动作协议解析器 (StreamingDSLParser)
│   │   ├── GeminiTransceiver.swift    # Google /v1beta & OpenAI 兼容双通道 SSE 收发与滑窗压缩
│   │   ├── ActionExecutor.swift       # 虚拟指针、0x534B5944 合成魔数注入与批级微借还
│   │   ├── InputInterruptionMonitor.swift # 独立高优线程 CGEventTap 真人输入追踪与 Esc/⌘. 急停
│   │   ├── LiveAudioEngine.swift      # 纯麦克风采集、自适应底噪门限与 48k->16k 抗混叠重采样
│   │   ├── GeminiLiveSession.swift    # Gemini Live Bidi WebSocket 静默语音转写与幻觉过滤
│   │   ├── PermissionHelper.swift     # macOS 辅助功能 / 屏幕录制权限检测与引导
│   │   ├── VirtualCursorEvents.swift  # 虚拟光标视觉反馈事件模型
│   │   └── DiagnosticLog.swift        # 运行时毫秒级遥测日志 (/tmp/openskydive.log)
│   └── OpenSkydive/                   # 原生 macOS 桌面宿主应用
│       ├── OpenSkydiveMain.swift      # 应用生命周期、菜单栏常驻与 CLI 入口
│       ├── FloatingComposerWindow.swift # .nonactivatingPanel 毛玻璃悬浮面板与配置抽屉
│       ├── OverlayCanvasPanel.swift   # 全屏透明点击穿透虚拟光标与动效画布
│       └── GlobalHotKey.swift         # Carbon 全局热键 (⌥Space / ⌥V)
├── Tests/
│   └── OpenSkydiveTests/              # Swift Testing 核心单元测试套件
├── scripts/
│   ├── setup-local-asr.sh             # 安装本地语音识别环境及模型
│   ├── setup-cert.sh                  # 一键生成本机固定代码签名证书（永久保留 macOS 权限）
│   └── build-app.sh                   # Release 编译并打包签名 dist/SlimSkydive.app
└── docs/
    ├── architecture.md                # OpenSkydive 系统架构、模块与 Micro-DSL 详细设计文档
    ├── skydive-architecture-analysis.md # OpenAI Skydive 客户端架构与 WebRTC 机制逆向分析
    ├── skydive-inference-speed-analysis.md # 云端推理极低延迟原理深度拆解
    └── open-skydive-blueprint.md      # 从零复刻的第一性原理设计蓝图
```

---

## 🚀 在 macOS 上编译与运行

### 1. 环境要求
- **操作系统**：macOS 14.0+（Sonoma / Sequoia / Tahoe，推荐 Apple Silicon Mac）
- **编译工具链**：Xcode 16+ 或 Xcode Command Line Tools（需包含 **Swift 6.0+**）
  ```bash
  swift --version
  ```

### 2. （推荐首次执行一次）生成本机固定代码签名证书
macOS 的「辅助功能」与「屏幕录制」权限与应用的签名绑定。运行一次以下脚本可在你的本机登录钥匙串生成名为 `"OpenSkydive Local Dev"` 的本地自签代码签名证书——**此后无论你修改多少次代码、重新编译多少次，macOS 系统授权都永久有效，无需重复开关权限**：

```bash
./scripts/setup-cert.sh
```
> 注：脚本会在钥匙串导入证书时请求一次 macOS 系统密码 / Touch ID 信任确认。如果跳过此步，`build-app.sh` 也能使用临时 ad-hoc 签名正常打包运行。

### 3. 编译并打包为独立 macOS `.app` 运行（主力方式）

```bash
# 1. Release 编译并打包签名到 ./dist/SlimSkydive.app
./scripts/build-app.sh

# 2. 启动桌面常驻应用
open ./dist/SlimSkydive.app
```

首次启动时，悬浮窗会自动检测权限状态并提供一键跳转按钮，请在 **系统设置 → 隐私与安全性** 中为 `SlimSkydive.app` 勾选：
1. **辅助功能（Accessibility）**：用于注入键鼠操作与监听 `Esc` 急停；
2. **屏幕与系统音频录制（Screen Recording）**：用于常驻 `ScreenCaptureKit` 观察桌面；
3. **麦克风（Microphone，可选）**：首次点击 `🎙️ 语音(⌥V)` 时按需授权即可。

### 4. 配置模型与 API Key（两种方式任选）

- **方式 A：悬浮窗可视化配置（最简单）**
  启动应用后点击悬浮窗右上角 **`⚙️`**，选择协议通道（`Google Gemini 原生` 或 `OpenAI 兼容 / 中转站`），填入 API Key 后点击 **保存配置** 即可（自动持久化至本机 `UserDefaults`）。
- **方式 B：项目根目录 `.env` 文件配置**
  ```bash
  cp .env.example .env
  ```
  按需编辑 `.env`（已被 `.gitignore` 严格忽略，不会提交到 Git）：
  - 若配置了 Google 官方 `GEMINI_API_KEY`，即可直接启用 **`🚀直连` (`gemini-3.5-flash-lite`)** 低延迟通道与 **`🎙️ 语音(⌥V)` (`gemini-3.1-flash-live-preview`)** 全双工静默语音发令；
  - 若同时配置了 OpenAI 兼容接口（`OPENSKYDIVE_BASE_URL` + `OPENSKYDIVE_API_KEY`），可在悬浮窗上一键无缝切换 **`⚡极速` (`qwen3-vl-plus`) / `🚀直连` / `🧠深度` (`gpt-6.1-sol`)**。

<a id="local-asr"></a>

### 5. 启用本地 ASR（Apple Silicon，可选）

首次打开应用默认使用 Gemini Live。要让麦克风音频在 Mac 上转写，需要手动安装一次 Nemotron 模型。

1. 在下载的 `ning-dev` 仓库根目录运行以下命令。需要联网，并准备好 Python 3（已验证 Python 3.12）。

   ```bash
   ./scripts/setup-local-asr.sh
   ```

   脚本会创建独立 Python 环境，下载 160 ms 和 320 ms 两套 INT8 ONNX 模型（合计约 1.36 GB），校验 SHA-256 后保存到 `~/Library/Application Support/SlimSkydive/asr`。如需指定 Python，可在命令前加上 `PYTHON=/path/to/python3`。
2. 打开 SlimSkydive，按 **⌥Space** 呼出面板，在 **语音输入** 下拉框选择 **本地 Nemotron**。
3. 按 **⌥V** 开始监听，首次使用时允许麦克风访问。等面板显示 **4/4 本地模型已就绪** 后说一句话，即可在 ASR 气泡中看到流式转写。再次按 **⌥V** 结束监听。

后续开启本地识别时，应用直接从磁盘加载所选模型。麦克风音频在本机以 16 kHz 单声道逐块识别；若选用 Jev 判定，定稿文本会发给 Jev，桌面任务仍按配置路由。

主面板可调整以下参数。设置会自动保存；监听期间修改会重新加载识别器，并丢弃尚未定稿的半句话。

| 参数 | 可选值 | 默认值 |
| --- | --- | --- |
| 语言提示 | 中文、英语、自动 | 中文 |
| 模型分块 | 160、320 ms，对应不同的编码器 | 320 ms |
| CPU 推理线程 | 1、2、4、6、8 | 4 |
| 句末静音 | 400、600、800、1000、1200、1600 ms，较长值允许句中停顿 | 800 ms |

运行 `SLIM_TEST_LOCAL_ASR=1 swift test` 可启用真实模型集成测试。测试使用系统 Tingting 声音生成普通话指令，按麦克风的 64 ms 节奏从 Swift 送入识别进程，检查说话期间出现中间结果、句末仅提交一次。模型来源见 [NVIDIA 模型卡](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b)、[160 ms ONNX 导出](https://huggingface.co/csukuangfj2/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-160ms-int8-2026-06-11) 和 [320 ms ONNX 导出](https://huggingface.co/Masterx/sherpa-onnx-nemotron-3.5-asr-streaming-0.6b-320ms-2026-06-11)。

### 查看语音和任务的执行时间

本地模型进度条按启动识别进程、导入推理库、加载 ONNX 权重、创建识别流的实际事件更新，达到 4/4 时可开始识别。实时转写展示当前半句话，最近定稿保留上一个完整识别结果，执行桌面任务期间也能阅读。

主面板的执行时间线保留最近 30 秒，每格 250 ms。点击任意格可冻结画面，查看这一格的起止时刻和所有活动；点“继续”返回实时画面。浅色格为空闲，彩色表示该阶段在格内发生过。多行同时着色表示活动落在同一时间片，短事件可能在片内先后发生。

屏幕帧入缓存记录 ScreenCaptureKit 实际交付的完整帧。本地解码使用 Python 识别进程的单调时钟计时。云端转写记录客户端收到文字的时刻。LLM 等待首字从发送请求开始，流式响应从第一个有效文本片段持续到客户端结束消费响应，涵盖流式执行动作的等待时间。

### 6. 命令行开发构建、单次执行与单元测试

```bash
# Debug 编译
swift build

# 运行全套单元测试
swift test
# 本机 Command Line Tools（Swift 6.2.4） 需要显式指定 Testing.framework。
# 添加 SLIM_TEST_LOCAL_ASR=1 会同时验证两个本地模型分块。
fw=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
SLIM_TEST_LOCAL_ASR=1 swift test \
  -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
  -Xswiftc -F -Xswiftc "$fw" \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing \
  -Xlinker -F"$fw" -Xlinker -rpath -Xlinker "$fw"

# 命令行直接执行单次任务并在终端输出逐帧毫秒级遥测
swift run OpenSkydive "帮我打开浏览器搜索 OpenAI Skydive"

# 查看实时诊断与延迟日志
tail -f /tmp/openskydive.log
```

---

## ⌨️ 快捷键与交互速查

| 快捷键 / 口令 | 功能说明 |
| --- | --- |
| **`Option + Space` (`⌥Space`)** | 随时呼出 / 隐藏不抢焦点的悬浮输入面板（自动定位到鼠标所在屏幕） |
| **`Option + V` (`⌥V`)** | 全局一键开启 / 关闭「只听不说」全双工实时语音发令 |
| **`Return` (`↵`)** | 提交当前指令（执行期间自动清空输入框，完成后可连续多轮追问） |
| **`Cmd + K` (`⌘K`)** | 清空多轮上下文并开启新对话 |
| **`Esc` / `Cmd + .` (`⌘.`)** | `<1ms` 硬件级紧急停止当前动作批次、释放所有修饰键并隐藏虚拟光标 |
| **语音说：“停” / “停一下”** | 全双工语音模式下随时语音急停当前执行任务 |
| **执行中途直接说新指令** | **Live Steering（飞行中改向）**：自动安全取消旧任务并无缝切入新目标 |

---

## 🗺️ Roadmap（已完成里程碑 vs 待办规划）

### ✅ 已完成（Milestone 1 ~ `v0.5.0`）

- [x] **零依赖 Swift 6 原生宿主与权限工程**
  - [x] 单进程菜单栏常驻 App + `.nonactivatingPanel` 零抢焦点毛玻璃悬浮窗
  - [x] Carbon 全局快捷键（`⌥Space` 面板唤起、`⌥V` 语音开关）
  - [x] 本地固定签名证书脚本 (`setup-cert.sh`) 解决重编译 TCC 权限失效问题
  - [x] 可展开、一键复制、URL 自动高亮可点击的多行回答卡片与多轮对话记忆
- [x] **极速感知与混合定位管线**
  - [x] `ScreenCaptureKit` 10fps 常驻帧缓冲 + 自身窗口/虚拟光标物理隐身
  - [x] `1280px` 边缘轻量刻度 JPEG（`~100KB`）+ 多屏负坐标 `0..1000` 双向精确映射
  - [x] `AXUIElement` 48ms 实时交互控件坐标提取 + 按需 `inspect X,Y` 深挖
  - [x] 全屏应用伴生窄条窗口（`NSToolbarFullScreenWindow`）过滤与 `kAXRaiseAction` 跨屏聚焦
- [x] **流式动作协议与双通道推理**
  - [x] `StreamingDSLParser` 行级即时执行 + `text ` 字符级 `Instant Typing` 流式键入
  - [x] Google Gemini `/v1beta` 官方直连 SSE 与 OpenAI `/v1/chat/completions` 兼容 SSE 双通道 + 连接预热
  - [x] `RollingContext` 滑动窗口图像裁剪（仅保留最近 2 帧图像，历史降级为文本轨迹）
  - [x] `<5ms` `LocalReflexRouter` 本地高频原子动作反射短路 + 连续无效动作破环自愈
- [x] **非抢占式虚拟鼠标与全双工静默语音**
  - [x] 全屏透明穿透 `OverlayCanvasPanel` 青色 AI 虚拟光标、飞行动效与点击涟漪
  - [x] `0.0ms` 事件抑制消除、`0x534B5944` 合成魔数识别、批级焦点保持与真人鼠标毫秒级归还
  - [x] 纯麦克风采集 `LiveAudioEngine`（自适应底噪门限 + 抗混叠 16kHz 降采样 + 外设热插拔）
  - [x] `GeminiLiveSession` 全双工「只听不说」实时转写、外语歌词幻觉过滤、飞行中插话改向与语音急停

### 双屏视觉工作区

在悬浮窗中点击「工作区 · 单屏」，选取带有显示器名称的「双屏」组合。菜单栏 🪂 的「选择工作区」也可以打开同一个菜单。如果菜单只提供「单屏」，请在 macOS「系统设置 → 显示器」中将第二块屏幕设为扩展显示器。

选择后，从浮窗输入任务或用语音发令。例如，在左屏打开 PDF，右屏打开备忘录，输入「把左屏表格中的预算和实际支出抄到右屏备忘录，再核对一遍」。

每轮向配置的视觉模型发送两张 JPEG：当前操作屏的详图（长边最多 1280 像素）及另一屏的缩略图（最多 640 像素），并附上两屏的桌面位置。第一步以菜单组合中的第一块屏为操作屏。模型用单独一行 `display 1` 或 `display 2` 切换，下轮收到新详图后按目标屏自身的 `0..1000` 坐标操作。键盘输入会检查前台应用的焦点窗口所在屏幕。

选择其他组合或单屏会清空本轮会话历史。新会话默认单屏。布局改变或显示器断开时，重新选择工作区后可继续。本版支持两块独立扩展屏，拖拽限于当前屏幕。

**双屏验收**：分别将副屏放在主屏左侧和上方，在同一应用的两块屏幕各打开一个文档，执行跨屏抄录，检查文字只进入目标文档。再次执行任务并在等待响应时拔下副屏，检查任务中断。对同一任务分别记录单屏和双屏日志中的逐步 JPEG 大小及总耗时；JPEG 大小为本轮图像的编码大小。

### 屏幕圈画与引导

在浮窗点亮「引导」，输入「框出右屏应用里的导出按钮」或「教我在这个应用里导出透明背景」。模型可以画矩形、椭圆和箭头，并加上短标签。标注浮层允许鼠标穿透，可以直接点击框内的按钮。引导模式的点击、键入和滚动由用户完成。

需要逐步操作时，完成当前提示后点「下一步」，应用会重新截图并给出下一条提示。双屏工作区会在目标屏上显示标注，切换目标屏时清除旧标注。可以从菜单栏 🪂 选择「清除屏幕批注」，退出引导也会清除标注。

批注使用 `box X1,Y1,X2,Y2 "标签"`、`circle X1,Y1,X2,Y2 "标签"` 或 `arrow X1,Y1,X2,Y2 "标签"`，坐标对应当前详图的 `0..1000` 网格。标签可省略。普通模式也可直接请求圈画。

要把字写在图形内部，可以说「框出这个按钮，在框内写『点这里』」。矩形和圆形支持 `inside "文字"`，例如 `box 120,200,400,320 inside "点这里"`。图形太小时，文字会显示在旁边。

长批注会按可用宽度自动换行。也可以指定分行，例如 `box 120,200,400,320 inside "第一步：点击导出\n第二步：选择 PNG"`。

### 🚧 待办规划（Next Milestones — 持续逼近原版 Skydive 极限）

- [ ] **P0 · 云端有状态持久长连接（突破每步 HTTP 截图重传瓶颈）**
  - [ ] 接入有状态 WebSocket 推理协议（如 OpenAI Responses WebSocket `previous_response_id` 服务端 KV Cache 驻留 / Gemini Live 多模态持久会话），消除每轮循环重复上传上一帧 Base64 图像的带宽与 Prefill 开销。
- [ ] **P0 · 专用 GUI 动作小模型推理后端（100~200ms 级 TTFT）**
  - [ ] 对接自托管 **SGLang / vLLM / Apple MLX** 部署专门针对 `0..1000` Micro-DSL 微调的视觉动作小模型（如 `UI-TARS-1.5-7B` / `Qwen2.5-VL-7B`），开启 Prefix Caching 与针对低熵动作指令的 Speculative Decoding（推测解码）。
- [ ] **P1 · 像素帧差分与画面静止自适应节奏（Visual Settle & Diff Detector）**
  - [ ] 利用常驻 `SCStream` 连续帧计算局部像素变化率：网页加载/滚轮惯性尚未静止时自动顺延抓帧，画面瞬间就绪时提前结束 `postBatchSettleMs` 立即进入下一步。
- [ ] **P1 · 多显示器缩略图拼接与无缝跨屏视野（Multi-Display Composition）**
  - [ ] 对标原版 `MultiDisplayComposition`，支持在同一推理帧侧边栏附带副屏缩略图，使单次复合任务（如“把左屏论文里的公式抄到主屏备忘录”）无需手动切换锁定屏幕即可自动跨屏流转。
- [x] **P2 · 屏幕实时圈画批注**。支持框选、椭圆、箭头、短标签和逐步引导。
- [ ] **P2 · 高风险操作护栏（Safety Guardian）**。在发送消息、删除文件、付款提交等操作前，显示目标及待执行动作以供确认。
- [ ] **P2 · 端侧离线低延迟流式语音识别（On-Device Streaming ASR）**
  - [ ] 增加基于 macOS 原生 `SFSpeechRecognizer` / Apple Silicon 本地 `WhisperKit` / `SenseVoice` 的端侧流式语音通道选项，在无外网 WebSocket 或弱网环境下依然实现 `<200ms` 零抖动离线语音发令。

---

## 📚 设计与逆向文档索引

- **[系统架构与工程设计文档 (docs/architecture.md)](./docs/architecture.md)**：OpenSkydive 模块分层、全链路数据流图、Micro-DSL 语法规范与非抢占式虚拟光标原理。
- **[OpenAI Skydive 架构逆向分析 (docs/skydive-architecture-analysis.md)](./docs/skydive-architecture-analysis.md)**：单进程 WebRTC 0-RTT 预留票据、H.264 SEI 帧同步与进程内控制闭环拆解。
- **[云端极低延迟推理原理拆解 (docs/skydive-inference-speed-analysis.md)](./docs/skydive-inference-speed-analysis.md)**：热 KV Cache 增量视频流注入与推测解码加速分析。
- **[从零复刻实战蓝图 (docs/open-skydive-blueprint.md)](./docs/open-skydive-blueprint.md)**：OpenSkydive 立项之初的第一性原理架构裁剪路线。
