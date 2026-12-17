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

开启桌面控制后，以下长任务会走本地流程，其他任务继续使用模型。测试时保持 Chrome 在前台，执行过程中不要切换窗口。

- “谷歌搜索三星，把前五个网址保存到 VS Code 新文档。” 读取 Google 结果页前五个带标题的不同链接，保存到 `~/SlimSkydive/Exports/` 下的新文本文件，在 VS Code 中打开。无法直接解析的地址标记为 Google 跳转。
- “玩二零四八游戏，连玩十步。” 使用 Chrome 的 `2048game.com`，从当前棋盘继续或打开新标签页。每步确认方块移动和新方块出现，遇到不符合预期的棋盘则停止。

## 开发与验证

界面放在 `app/Sources/SlimSkydiveApp`，采集、输入和悬浮层放在 `app/Sources/SlimSkydiveKit`。后端位于 `src/slimskydive`，包含 API、语音处理、桌面动作和 MCP 服务。

在项目虚拟环境安装 pytest 后，运行 `.venv/bin/python -m pytest -q` 和 `swift test --package-path app`。仅修改 Python 时可使用 `.venv/bin/python scripts/iterate.py reload`。验证客户端改动时使用 `app/scripts/bundle.sh --preview` 单独构建。参阅[性能测试说明](scripts/perf/README.md)和[插件说明](plugin/slimskydive-computer-use/README.md)。

许可证和来源见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。
