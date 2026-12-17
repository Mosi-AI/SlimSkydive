#!/bin/bash
# Two small vision requests using a generated color swatch, never the desktop.
set -euo pipefail
cd "$(dirname "$0")/.."
set -a
source .env.local
set +a
exec .venv/bin/python - <<'PY'
import asyncio
import base64
import io
import json

from PIL import Image
from slimskydive.config import load_config
from slimskydive.llm.client import UnifiedDualModeLLM

cfg = load_config("config.toml").llm
if cfg.base_url != "https://www.dmxapi.cn/v1" or not cfg.api_key():
    raise SystemExit("请先在 .env.local 配置 DMXAPI 地址和 SKYDIVE_API_TOKEN。")

async def main():
    buf = io.BytesIO()
    Image.new("RGB", (128, 128), "blue").save(buf, "PNG")
    url = "data:image/png;base64," + base64.b64encode(buf.getvalue()).decode()
    prompt = {"type": "text", "text": "What color is this? Reply with one English word."}
    messages = [{"role": "user", "content": [
        prompt, {"type": "image_url", "image_url": {"url": url}}
    ]}]
    client = UnifiedDualModeLLM(cfg)
    try:
        answer = "".join([s async for s in client.stream_fast_action(messages)])
        if answer.strip().lower().rstrip(".") != "blue":
            raise SystemExit("流式视觉回答未通过色块检查。")
        print("流式视觉调用通过。")
        prompt["text"] = 'Return JSON with key "color" and a one-word English color value.'
        result = await client.reflect_low_thinking(messages)
        if json.loads(result.content).get("color", "").lower() != "blue":
            raise SystemExit("JSON 视觉回答未通过色块检查。")
        print("JSON 视觉调用通过。")
    finally:
        await client.aclose()

asyncio.run(main())
PY
