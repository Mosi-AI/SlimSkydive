# SlimSkydive

<img src="app/Resources/BrandMark.png" width="88" alt="SlimSkydive">

SlimSkydive 是 macOS 语音桌面助手。悬浮窗负责录音、屏幕采集与标注，本地 Python 服务负责语音识别、指令匹配、浏览器操作和模型调用。

## 安装与启动

需要 macOS 14 或更新版本、Xcode 命令行工具和 Python 3.11 以上版本或 uv。在项目根目录运行以下命令。

```sh
./install.sh
test -e .env.local || cp .env.example .env.local
```

在 `.env.local` 填写视觉模型服务的 `SKYDIVE_API_BASE_URL`、`SKYDIVE_MODEL` 和 `SKYDIVE_API_TOKEN`。请勿提交密钥。运行 `open app/build/SlimSkydive.app` 启动。首次运行按系统提示授权麦克风、屏幕录制和辅助功能。应用标识或签名变化后可能需要重新授权。

可以说“打开谷歌浏览器”“谷歌搜索蓝鲸”“返回上一页”。按 Esc 可中断操作。默认在本机识别语音，视觉模型请求可能将截图和转写发送给配置的服务商。会话和截图保存在本地 `runs/` 目录。

## 开发与验证

界面放在 `app/Sources/SlimSkydiveApp`，采集、输入和悬浮层放在 `app/Sources/SlimSkydiveKit`。后端位于 `src/slimskydive`，包含 API、语音处理、桌面动作和 MCP 服务。

在项目虚拟环境安装 pytest 后，运行 `.venv/bin/python -m pytest -q` 和 `swift test --package-path app`。仅修改 Python 时可使用 `.venv/bin/python scripts/iterate.py reload`。验证客户端改动时使用 `app/scripts/bundle.sh --preview` 单独构建。参阅[性能测试说明](scripts/perf/README.md)和[插件说明](plugin/slimskydive-computer-use/README.md)。

许可证和来源见 [LICENSE](LICENSE) 与 [NOTICE](NOTICE)。
