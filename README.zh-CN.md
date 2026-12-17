# SlimSkydive

<img src="app/Resources/BrandMark.png" width="88" alt="SlimSkydive">

SlimSkydive 是 macOS 语音桌面助手。悬浮窗负责录音、屏幕采集与标注，本地 Python 服务负责语音识别、指令匹配、浏览器操作和模型调用。

## 安装与启动

需要 macOS 14 或更新版本、Xcode 命令行工具和 Python 3.11 以上版本或 uv。在项目根目录运行以下命令。

```sh
./install.sh
test -e .env.local || cp .env.example .env.local
```

## 配置 DMXAPI

从 [DMXAPI](https://dmxapi.cn/) 获取 API Key。下面以本项目测试过的模型为例。如果你的账号没有该模型的使用权限，请换成账号可用、支持图片输入的模型 ID。默认使用本地语音识别，无需单独配置 ASR 密钥。

### 方式一 · 在应用中填写

运行 `open app/build/SlimSkydive.app`，从菜单栏的小飞机进入设置。在 **Vision Reasoning LLM (OpenAI-Compatible)** 中填写以下三项，点击 **Save & Apply**。密钥保存在 macOS 钥匙串中。

| 设置项 | 填写内容 |
|---|---|
| API Base URL | `https://www.dmxapi.cn/v1` |
| Vision Model | `deepseek-v4.1-flash-1214` |
| Vision LLM API Key | 你的 DMXAPI 密钥 |

### 方式二 · 在项目根目录配置文件

执行上面的安装命令后，用 `nano .env.local` 打开文件。替换已有的三行，把 `YOUR_DMX_API_KEY` 换成自己的密钥。按 Ctrl+O、回车保存，再按 Ctrl+X 退出。

```dotenv
SKYDIVE_API_BASE_URL="https://www.dmxapi.cn/v1"
SKYDIVE_MODEL="deepseek-v4.1-flash-1214"
SKYDIVE_API_TOKEN="YOUR_DMX_API_KEY"
```

只需选一种方式。应用中已保存的设置或环境变量可能优先于文件。修改文件后，完全退出 SlimSkydive，再运行 `open app/build/SlimSkydive.app`。请勿把真实密钥写进 `.env.example` 或提交到 Git。

### 验证配置

应用启动后，在项目根目录运行 `.venv/bin/python scripts/iterate.py status`。核对模型名和 `token configured: True`。这只表示已读到密钥，尚未验证服务端能否接受它。

使用 **方式二** 时，可选运行 `bash scripts/check_dmxapi.sh`。脚本读取 `.env.local`，用生成的蓝色色块测试流式和 JSON 视觉调用，不读取桌面截图。两次请求可能产生费用。若返回 401，请核对密钥。若提示模型不可用，请检查模型 ID 和账号权限。

## 开始使用

首次运行按系统提示授权麦克风、屏幕录制和辅助功能。应用标识或签名变化后可能需要重新授权。

可以说“打开谷歌浏览器”“谷歌搜索蓝鲸”“返回上一页”。按 Esc 可中断操作。默认在本机识别语音，视觉模型请求可能将截图和转写发送给配置的服务商。会话和截图保存在本地 `runs/` 目录。

### 长任务录音

在监听状态下按一次 **Control + Option + 回车**，等小飞机显示 **Long REC** 再说话。停顿时只更新转写，不会提交。再按一次相同组合键提交整条指令，或按 **Esc** 取消。提交或取消后恢复普通监听。快捷键由 Python 后端监听，按键也可能传给当前应用。

**长任务使用逐步视觉决策。** 每一轮都截取主显示器，把当前画面、任务和已执行的动作发送给配置的视觉模型。模型可以选择一个 GUI 动作、报告完成或说明阻碍。任务不会通过网页元素树、游戏求解器、脚本或预设的跨应用流程执行。模型看不到被遮挡的内容，可能误读文字或漏掉结果。请在主屏幕演示，避免显示敏感信息。

两个演示都使用同一套视觉决策流程。可以先打开相应页面，然后用长任务快捷键录入以下指令。

- “谷歌搜索三星，把搜索结果里前三个产品的名称和价格，连同币种和分期信息，写进 VS Code 新建的空白文件。”
- “玩二零四八游戏，连玩十步。”

普通监听仍保留单步指令的本地快捷方式。

核对逐步决策时，查看会话目录的 `events.jsonl`。按 `visual_decision.frame_seq` 查找对应的 `screenshot.seq`，并对照该步的 `fast_action`。模型返回的完成状态需要结合最后一张截图核实。

## 开发与验证

界面放在 `app/Sources/SlimSkydiveApp`，采集、输入和悬浮层放在 `app/Sources/SlimSkydiveKit`。后端位于 `src/slimskydive`，包含 API、语音处理、桌面动作和 MCP 服务。

在项目虚拟环境安装 pytest 后，运行 `.venv/bin/python -m pytest -q` 和 `swift test --package-path app`。仅修改 Python 时可使用 `.venv/bin/python scripts/iterate.py reload`。验证客户端改动时使用 `app/scripts/bundle.sh --preview` 单独构建。参阅[性能测试说明](scripts/perf/README.md)和[插件说明](plugin/slimskydive-computer-use/README.md)。

许可证和来源见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。
