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

Set `SKYDIVE_API_BASE_URL`, `SKYDIVE_MODEL` and `SKYDIVE_API_TOKEN` in `.env.local` for a vision-capable provider. Keep credentials out of Git. Open the app with `open app/build/SlimSkydive.app`. Allow microphone, screen recording and accessibility when prompted. A new bundle identifier or code signature may require new grants.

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
