# SlimSkydive

<img src="app/Resources/BrandMark.png" width="88" alt="SlimSkydive">

[中文说明](README.zh-CN.md)

SlimSkydive is a macOS voice assistant for desktop and browser tasks. The floating companion handles microphone input, screen capture and overlays. A local Python service handles speech recognition, command matching and model calls.

## Run from source

Use macOS 14 or later, Xcode Command Line Tools and Python 3.11+ or uv. Run these commands from the checkout.

```sh
./install.sh
test -e .env.local || cp .env.example .env.local
```

## Configure DMXAPI

Get an API key from [DMXAPI](https://dmxapi.cn/). The example uses a model tested with this project. If your account lacks access, use an available model ID that supports image input. The default local speech recognizer needs no separate ASR key.

### Option 1 · App settings

Run `open app/build/SlimSkydive.app` and open Settings from the plane icon in the menu bar. Under **Vision Reasoning LLM (OpenAI-Compatible)**, enter the following values and click **Save & Apply**. The app stores the key in macOS Keychain.

| Field | Value |
|---|---|
| API Base URL | `https://www.dmxapi.cn/v1` |
| Vision Model | `deepseek-v4.1-flash-1214` |
| Vision LLM API Key | Your DMXAPI key |

### Option 2 · Local configuration file

After installation, run `nano .env.local` in the project root. Replace the three existing lines below, substituting your key for `YOUR_DMX_API_KEY`. Press Ctrl+O and Enter to save, then Ctrl+X to exit.

```dotenv
SKYDIVE_API_BASE_URL="https://www.dmxapi.cn/v1"
SKYDIVE_MODEL="deepseek-v4.1-flash-1214"
SKYDIVE_API_TOKEN="YOUR_DMX_API_KEY"
```

Choose one method. Saved app settings or environment variables can take precedence over the file. After editing the file, quit SlimSkydive completely and run `open app/build/SlimSkydive.app`. Keep real keys out of `.env.example` and Git.

### Verify the configuration

With the app running, run `.venv/bin/python scripts/iterate.py status` from the project root. Check the model name and look for `token configured: True`. This confirms the app loaded a key. It does not verify that DMXAPI accepts it.

For **Option 2**, you can also run `bash scripts/check_dmxapi.sh`. It reads `.env.local` and tests streaming and JSON vision responses with a generated blue image. It does not capture your desktop. The two requests may incur charges. Check your key for a 401 response and check the model ID and account access for model availability errors.

## First launch

Allow microphone, screen recording and accessibility when prompted. A new bundle identifier or code signature may require new grants.

Try “Open Safari”, “谷歌搜索蓝鲸” or “返回上一页”. Press Escape to interrupt. Speech recognition runs locally by default. Model requests may send screen content and transcripts to your configured provider. Local session history and captures are stored under `runs/`.

## Development

- `app/Sources/SlimSkydiveApp` contains the menu bar, settings and companion views.
- `app/Sources/SlimSkydiveKit` contains capture, input, overlays and the service connection.
- `src/slimskydive` contains the Python service, speech pipeline, desktop actions and MCP server.
- `scripts/perf` contains [voice and browser benchmarks](scripts/perf/README.md).
- `plugin/slimskydive-computer-use` contains the optional [MCP integration](plugin/slimskydive-computer-use/README.md).

Install pytest in the project environment for development. Run `.venv/bin/python -m pytest -q` and `swift test --package-path app`. Use `.venv/bin/python scripts/iterate.py reload` for Python-only changes. Use `app/scripts/bundle.sh --preview` to build a separate native candidate.

## License

See [LICENSE](LICENSE) and [NOTICE](NOTICE) for licensing, attribution and changes.
