"""Opt-in native Computer Use probe, restricted to the solid-color scroll fixture."""
import asyncio
import base64
import os
from urllib.parse import urlsplit

import requests

from .metrics import clock

MODEL = "gpt-6.1-terra"
REASONING = {"effort": "none", "summary": None}


def screenshot(frame):
    from .bench import solid
    if frame.pixels.size != (250, 85) or not solid(frame.pixels):
        raise ValueError("relay_board_obscured")
    return "data:image/jpeg;base64," + base64.b64encode(frame.jpeg()).decode("ascii")


def computer_call(data):
    if data.get("status") != "completed" or data.get("model") != MODEL:
        raise ValueError("relay_unexpected_response")
    reasoning = data.get("reasoning") or {}
    if reasoning.get("effort") != "none" or reasoning.get("summary") is not None:
        raise ValueError("relay_wrong_reasoning")
    outputs = data.get("output") or []
    calls = [o for o in outputs if o.get("type") == "computer_call"]
    if len(calls) != 1 or any(o.get("type") not in {"computer_call", "reasoning", "message"}
                              or o.get("summary") for o in outputs):
        raise ValueError("relay_unexpected_output")
    call = calls[0]
    if call.get("pending_safety_checks") or not call.get("call_id"):
        raise ValueError("relay_action_blocked")
    actions = call.get("actions") or []
    if len(actions) != 1:
        raise ValueError("relay_expected_single_action")
    return call["call_id"], actions[0]


def is_scroll(action):
    return (action.get("type") == "scroll" and action.get("scroll_x", 0) == 0
            and action.get("scroll_y") == 120
            and type(action.get("x")) is int and 0 <= action["x"] < 250
            and type(action.get("y")) is int and 0 <= action["y"] < 85)


class Relay:
    def __init__(self):
        base = os.getenv("RELAY_BASE_URL", "").strip().rstrip("/")
        self.key = os.getenv("RELAY_API_KEY", "").strip()
        parts = urlsplit(base)
        if not (parts.scheme == "https" and parts.hostname and self.key) or any(
                (parts.username, parts.password, parts.query, parts.fragment)):
            raise RuntimeError("Set RELAY_BASE_URL (HTTPS API root) and RELAY_API_KEY in .env")
        self.url = base + "/responses"

    def request(self, history, timeout):
        body = {"model": MODEL, "reasoning": REASONING, "store": False,
                "tools": [{"type": "computer"}], "input": history}
        try:
            response = requests.post(self.url, json=body, timeout=timeout, allow_redirects=False,
                                     headers={"Authorization": "Bearer " + self.key})
            if response.status_code != 200:
                raise ValueError(f"relay_http_{response.status_code}")
            return response.json()
        except requests.RequestException:
            raise ValueError("relay_connection_or_json_error") from None

    async def confirm(self, ctrl, turn, action):
        # Never pass free-form user input, microphone data or the actual desktop to the relay.
        if ctrl.args.command != "bench" or action.name != "scroll" or action.count != 1 or (
                action.args.get("direction") != "down"):
            raise ValueError("relay_outside_benchmark")
        history = [{"role": "user", "content": [
            {"type": "input_text", "text": "My scroll test app on a 250 x 85 virtual screen. "
             "Use the computer tool to scroll down one notch (120 px) at the center exactly once. "
             "Return only that one scroll action."},
            {"type": "input_image", "image_url": screenshot(ctrl.screen.read())}]}]
        turn.relay_start = clock()
        try:
            for attempt in range(2):
                if turn is not ctrl.current or ctrl.done.is_set() or not ctrl.accepting:
                    raise ValueError("interrupted")
                remaining = ctrl.args.timeout - (clock()-turn.endpoint)
                if remaining <= 0:
                    raise ValueError("relay_timeout")
                turn.relay_requests += 1
                async with asyncio.timeout(remaining):
                    data = await asyncio.to_thread(self.request, history, remaining)
                call_id, proposal = computer_call(data)
                if is_scroll(proposal):
                    return
                if attempt or proposal.get("type") != "screenshot":
                    raise ValueError("relay_wrong_action")
                history.extend(data["output"])
                history.append({"type": "computer_call_output", "call_id": call_id,
                                "output": {"type": "computer_screenshot",
                                           "image_url": screenshot(ctrl.screen.read())}})
        except TimeoutError:
            raise ValueError("relay_timeout") from None
        finally:
            turn.relay_end = clock()
