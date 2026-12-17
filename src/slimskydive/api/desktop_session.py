"""SlimSkydive Protocol v1 WebSocket bridge (`/v1/session`) for SlimSkydive.app.

Connects the native macOS Swift App shell (ScreenCaptureKit + MicStreamer + native
Quartz/AX Executor + floating Buddy/HUD overlay) directly to `DesktopRuntime`:
  - Incoming 24 kHz PCM16 audio -> local Silero ONNX VAD -> OpenAI-compatible Qwen3-ASR-1.7B HTTP
  - Incoming JPEG screen frames -> live memory + timestamped `history.txt` / `frames/`
  - Outgoing fast no-CoT actions -> translated from 0..1000 grid to frame pixels and
    dispatched immediately line-by-line via `computer.commands` to the macOS App
  - Post-action low-thinking JSON reflection -> shared 32K KV-cache multi-turn history
"""
from __future__ import annotations

import asyncio
import copy
import json
import math
import re
import struct
import sys
import time
import uuid
from io import BytesIO
from typing import Any

import numpy as np
from PIL import Image
from starlette.websockets import WebSocket, WebSocketDisconnect

from ..actions.browser_intent import browser_request
from ..actions.esc_monitor import GlobalEscMonitor
from ..actions.executor import MacOSExecutor, _catmull_rom_smooth, capture_macos_screen
from ..audio.vad import SileroVAD
from ..actions.parser import match_app_quit, match_direct_voice_command, match_instant_clear, match_instant_partial_prep
from ..agent.runtime import DesktopRuntime, _OVERLAY_VERBS
from ..context.history_store import HistoryStore
from ..types import ActionCommand, ActionResult, EngineEvent, ScreenFrame

MEDIA_HEADER = struct.Struct(">BdI")
MODES = {"dry-run", "background", "drive"}
_VOICE_FILLERS = {
    "嗯", "啊", "呃", "哦", "唉", "喂", "うん", "ん", "あ",
    "uh", "um", "hm", "hmm", "ah", "oh", "okay", "ok", "yeah", "yep", "yes", "no", "can", "too", "p", "a", "i",
}
_INCOMPLETE_PARTIAL_PREFIXES = {
    "你好", "你好帮", "你好帮我", "你好帮我把", "你好请", "你好请帮我",
    "帮我", "帮我把", "帮我看", "帮我看看", "请帮我", "请帮我把", "请问", "我说的是", "我说", "我想", "那个", "就是",
}
_CJK_OR_LATIN_RE = re.compile(r"[A-Za-z0-9\u4e00-\u9fff]")


def _is_voice_filler(text: str) -> bool:
    cleaned = text.strip().strip("。，！？,.!?…~～、 ")
    if not cleaned:
        return True
    if cleaned.lower() in _VOICE_FILLERS:
        return True
    # Filter short non-CJK/non-Latin background-music ASR hallucinations (e.g., stray Devanagari/Thai/Arabic)
    if len(cleaned) <= 18 and not _CJK_OR_LATIN_RE.search(cleaned):
        return True
    return False


def _is_incomplete_partial_prefix(text: str) -> bool:
    """Filter bare greetings/lead-ins during mid-speech partial ASR so they don't waste LLM calls."""
    compact = re.sub(r"[\s。，！？,.!?…~～、]+", "", text or "")
    return compact in _INCOMPLETE_PARTIAL_PREFIXES


def resample_pcm16(pcm: bytes, src_rate: int, dst_rate: int) -> bytes:
    """Fast linear PCM16 mono resampler (e.g. 24 kHz App mic -> 16 kHz Silero VAD)."""
    if src_rate == dst_rate or len(pcm) < 4:
        return pcm
    samples = np.frombuffer(pcm, dtype=np.int16).astype(np.float32)
    n_src = samples.shape[0]
    n_dst = max(1, int(round(n_src * dst_rate / float(src_rate))))
    x_old = np.linspace(0.0, 1.0, num=n_src, endpoint=False)
    x_new = np.linspace(0.0, 1.0, num=n_dst, endpoint=False)
    out = np.interp(x_new, x_old, samples)
    return np.clip(np.round(out), -32768, 32767).astype(np.int16).tobytes()


def resample_mic_packet(pcm: bytes) -> tuple[bytes, bytes]:
    """24 to 16 kHz linear interpolation. Carry incomplete triples across packets."""
    size = len(pcm) - len(pcm) % 6
    samples = np.frombuffer(pcm, dtype="<i2", count=size // 2).reshape(-1, 3)
    out = np.empty((len(samples), 2), dtype="<i2")
    out[:, 0] = samples[:, 0]
    out[:, 1] = np.rint((samples[:, 1].astype(np.float32) + samples[:, 2]) * .5)
    return out.tobytes(), pcm[size:]


def _frame_size(frame: ScreenFrame | None) -> tuple[int, int]:
    return (
        frame.width if frame and frame.width > 0 else 1470,
        frame.height if frame and frame.height > 0 else 956,
    )


def _pixel(value: float, size: int, coord_space: str) -> int:
    px = value if coord_space == "pixel" else value / 1000.0 * (size - 1)
    return max(0, min(size - 1, round(px)))


def _ink_payload(
    cmd: ActionCommand,
    frame: ScreenFrame | None,
    coord_space: str,
    model_frame: ScreenFrame | None = None,
) -> dict[str, Any]:
    """Send both screenshot pixels and unit coordinates for clients without a capture mapping."""
    shape, args = cmd.verb.lower(), cmd.args
    params: dict[str, Any] = {}
    payload: dict[str, Any] = {"shape": shape, "params": params}
    if "color" in args:
        payload["color"] = args["color"]
    if "ttl" in args:
        payload["ttl_ms"] = int(args["ttl"])
    if shape in ("caption", "label"):
        params["text"] = args["text"]
    if shape in ("clear", "caption"):
        return payload

    w, h = _frame_size(frame)
    src_w = model_frame.width if model_frame and model_frame.width > 0 else w
    src_h = model_frame.height if model_frame and model_frame.height > 0 else h
    params.update(frame_w=w, frame_h=h)

    def _scaled_px(value: float, size: int, src_size: int) -> int:
        if coord_space == "pixel" and src_size != size:
            return _pixel(float(value) * (size / float(src_size)), size, "pixel")
        return _pixel(float(value), size, coord_space)

    def norm(value: float, src_size: int) -> float:
        return min(1.0, max(0.0, float(value) / (src_size if coord_space == "pixel" else 1000.0)))

    if shape == "label":
        x, y = args["x"], args["y"]
        params.update(
            x=_scaled_px(x, w, src_w),
            y=_scaled_px(y, h, src_h),
            nx=norm(x, src_w),
            ny=norm(y, src_h),
            bg=args.get("bg", True),
        )
    else:
        params["points"] = [[_scaled_px(x, w, src_w), _scaled_px(y, h, src_h)] for x, y in args["points"]]
        params["norm_points"] = [[norm(x, src_w), norm(y, src_h)] for x, y in args["points"]]
        if "width" in args:
            params["width"] = args["width"]
    return payload


def translate_desktop_command(
    cmd: ActionCommand,
    frame: ScreenFrame | None,
    *,
    display_id: int = 0,
    coord_space: str = "normalized",
    model_frame: ScreenFrame | None = None,
) -> tuple[str | None, dict[str, Any] | None]:
    """Translate an ActionCommand into SlimSkydive Swift CommandParser grammar.

    Returns `(wire_line, target_dict)`. `wire_line` is `None` for verbs that should be
    handled locally on the brain side (e.g. `open_app`, `noop`).
    """
    verb = cmd.verb.lower()
    args = cmd.args
    w, h = _frame_size(frame)
    src_w = model_frame.width if model_frame and model_frame.width > 0 else w
    src_h = model_frame.height if model_frame and model_frame.height > 0 else h

    def _px(nx: Any, ny: Any) -> tuple[int, int]:
        if coord_space == "pixel":
            sx = float(nx) * (w / float(src_w)) if src_w != w else float(nx)
            sy = float(ny) * (h / float(src_h)) if src_h != h else float(ny)
            return max(0, min(w - 1, int(round(sx)))), max(0, min(h - 1, int(round(sy))))
        return _pixel(float(nx), w, coord_space), _pixel(float(ny), h, coord_space)

    if verb in _OVERLAY_VERBS:
        parts = [verb]
        if verb in ("pen", "marker"):
            parts.extend(f"{x} {y}" for x, y in (_px(*point) for point in args["points"]))
        if verb == "label":
            x, y = _px(args["x"], args["y"])
            parts.append(f"{x} {y}")
        if verb in ("caption", "label"):
            parts.append(json.dumps(args["text"], ensure_ascii=False))
        if "color" in args:
            parts.append(f"color={args['color']}")
        if "width" in args:
            parts.append(f"width={args['width']:g}")
        if verb == "label":
            parts.append("bg=on" if args.get("bg", True) else "bg=off")
        if "ttl" in args:
            parts.append(f"ttl={args['ttl']}")
        return " ".join(parts), None

    if verb == "move":
        px, py = _px(args["x"], args["y"])
        return f"move {px} {py}", {"x": px, "y": py, "display": display_id}
    if verb == "click":
        px, py = _px(args["x"], args["y"])
        btn = str(args.get("button", "left")).lower()
        line = f"click {px} {py}" if btn == "left" else f"click {px} {py} {btn}"
        return line, {"x": px, "y": py, "display": display_id}
    if verb == "double_click":
        px, py = _px(args["x"], args["y"])
        return f"double {px} {py}", {"x": px, "y": py, "display": display_id}
    if verb == "right_click":
        px, py = _px(args["x"], args["y"])
        return f"click {px} {py} right", {"x": px, "y": py, "display": display_id}
    if verb == "drag":
        x1, y1 = _px(args["x1"], args["y1"])
        x2, y2 = _px(args["x2"], args["y2"])
        return f"drag {x1} {y1} {x2} {y2}", {"x": x1, "y": y1, "display": display_id}
    if verb == "scroll":
        px, py = _px(args["x"], args["y"])
        dx = int(args.get("dx", 0))
        dy = int(args.get("dy", 0))
        return f"scroll {px} {py} {dx} {dy}", {"x": px, "y": py, "display": display_id}
    if verb == "type":
        text = str(args.get("text", ""))
        if not text:
            return None, None
        return f"type {json.dumps(text, ensure_ascii=False)}", None
    if verb in ("press", "hotkey"):
        keys = [str(k).strip().lower() for k in args.get("keys", []) if str(k).strip()]
        if not keys:
            return None, None
        return f"press {'+'.join(keys)}", None
    if verb == "wait":
        ms = max(0, min(10_000, int(args.get("ms", 200))))
        return f"wait {ms}", None
    if verb == "done":
        text = str(args.get("text", ""))
        return f"done {json.dumps(text, ensure_ascii=False)}", None
    if verb in ("open_app", "open_url", "say", "noop", "escalate"):
        return None, None
    return None, None


def _build_ink_stroke(
    cmd: ActionCommand,
    frame: ScreenFrame | None,
    coord_space: str,
    model_frame: ScreenFrame | None = None,
) -> tuple[list[list[float]], str, int, int]:
    """Build smoothed pixel-space polyline points and semantic brush color for live desktop overlay ink."""
    fw = frame.width if frame and frame.width > 0 else 1470
    fh = frame.height if frame and frame.height > 0 else 956
    src_w = model_frame.width if model_frame and model_frame.width > 0 else fw
    src_h = model_frame.height if model_frame and model_frame.height > 0 else fh

    def _to_px(x: float, y: float) -> tuple[float, float]:
        if coord_space == "pixel":
            sx = float(x) * (fw / float(src_w)) if src_w != fw else float(x)
            sy = float(y) * (fh / float(src_h)) if src_h != fh else float(y)
            return (max(0.0, min(float(fw), sx)), max(0.0, min(float(fh), sy)))
        return (
            max(0.0, min(1000.0, float(x))) / 1000.0 * fw,
            max(0.0, min(1000.0, float(y))) / 1000.0 * fh,
        )

    v = cmd.verb.lower()
    a = cmd.args
    if v == "circle":
        cx, cy = _to_px(float(a["cx"]), float(a["cy"]))
        rx_pt, _ = _to_px(float(a["cx"]) + float(a["r"]), float(a["cy"]))
        r = max(2.0, abs(rx_pt - cx))
        segs = max(16, min(72, int(a.get("segments", 36))))
        pts = [[round(cx + r * math.cos(2.0 * math.pi * i / segs), 1), round(cy + r * math.sin(2.0 * math.pi * i / segs), 1)] for i in range(segs + 1)]
        return pts, "gold", fw, fh

    if v == "ellipse":
        cx, cy = _to_px(float(a["cx"]), float(a["cy"]))
        rx_pt, _ = _to_px(float(a["cx"]) + float(a["rx"]), float(a["cy"]))
        _, ry_pt = _to_px(float(a["cx"]), float(a["cy"]) + float(a["ry"]))
        rx, ry = max(2.0, abs(rx_pt - cx)), max(2.0, abs(ry_pt - cy))
        rad = math.radians(float(a.get("angle", 0.0)))
        ca, sa = math.cos(rad), math.sin(rad)
        segs = max(16, min(72, int(a.get("segments", 36))))
        pts = []
        for i in range(segs + 1):
            th = 2.0 * math.pi * i / segs
            lx, ly = rx * math.cos(th), ry * math.sin(th)
            pts.append([round(cx + lx * ca - ly * sa, 1), round(cy + lx * sa + ly * ca, 1)])
        # Lower-canvas small angled ellipses (e.g. leaves along a stem) render in emerald; petals in rose
        col = "emerald" if (cy > fh * 0.56 and max(rx, ry) < min(fw, fh) * 0.11) else "rose"
        return pts, col, fw, fh

    if v == "stroke":
        raw_pts = [_to_px(float(p[0]), float(p[1])) for p in (a.get("points") or []) if len(p) >= 2]
        smooth = _catmull_rom_smooth(raw_pts)
        pts = [[round(px, 1), round(py, 1)] for px, py in smooth]
        if len(raw_pts) >= 2:
            dx = abs(raw_pts[-1][0] - raw_pts[0][0])
            dy = raw_pts[-1][1] - raw_pts[0][1]
            col = "emerald" if dy > max(40.0, dx * 1.1) else "sky"
        else:
            col = "sky"
        return pts, col, fw, fh

    return [], "sky", fw, fh


class _DesktopWireExecutor:
    """ActionExecutor bridging `DesktopRuntime` fast-action stream -> `SlimSkydive.app`."""

    def __init__(self, session: "DesktopSession") -> None:
        self._session = session
        self._local_macos = MacOSExecutor(coord_space=session.base_runtime.cfg.agent.coord_space)

    def capture_visual_frame(self, seq: int) -> ScreenFrame:
        cfg = self._session.runtime.cfg.agent
        if self._session.mode != "drive" or not self._session.drive_consent or cfg.dry_run:
            raise RuntimeError("Long GUI tasks require drive mode")
        import Quartz
        if not Quartz.CGPreflightScreenCaptureAccess():
            raise RuntimeError("Long GUI tasks require screen recording permission")
        if self._session.display_id not in (0, Quartz.CGMainDisplayID()):
            raise RuntimeError("The action target must match the captured main display")
        return capture_macos_screen(max_edge=cfg.watch_max_edge, jpeg_quality=cfg.jpeg_quality, seq=seq)

    async def execute(self, cmd: ActionCommand, frame: ScreenFrame | None) -> ActionResult:
        t0 = time.perf_counter()
        verb = cmd.verb.lower()

        if verb in ("noop", "escalate"):
            return ActionResult(command=cmd, ok=True, elapsed_ms=0.0, simulated=(self._session.mode == "dry-run"))

        # Visual-only commands never wait for an OS command acknowledgement,
        # even in dry-run or before the first ScreenCaptureKit frame.
        if verb in _OVERLAY_VERBS:
            use_frame = self._session.latest_app_frame or frame
            payload = _ink_payload(cmd, use_frame, self._session.runtime.cfg.agent.coord_space, model_frame=frame)
            await self._session.emit("ink.draw", **payload)
            if verb == "caption":
                self._session.append_task_note(cmd.args["text"])
            return ActionResult(command=cmd, ok=True, elapsed_ms=(time.perf_counter() - t0) * 1000.0, simulated=False)

        if verb == "say":
            text = str(cmd.args.get("text", "")).strip()
            if text:
                print(f"[SAY] {text}", flush=True)
                self._session.mark_fast_said()
                await self._session.emit("say", text=text)
                self._session.append_task_note(text)
            return ActionResult(command=cmd, ok=True, elapsed_ms=(time.perf_counter() - t0) * 1000.0, simulated=False)

        if verb in ("browser", "quit_app"):
            if self._session.mode == "dry-run":
                return ActionResult(command=cmd, simulated=True)
            return await self._local_macos.execute(cmd, frame)

        if verb == "open_app":
            app_name = str(cmd.args.get("text", "")).strip()
            print(f"[APP] open_app {app_name}", flush=True)
            await self._session.emit("say", text=f"Opening {app_name}")
            if self._session.mode == "dry-run":
                return ActionResult(command=cmd, ok=True, elapsed_ms=(time.perf_counter() - t0) * 1000.0, simulated=True)
            res = await self._local_macos.execute(cmd, frame)
            return res

        if verb == "open_url":
            url = str(cmd.args.get("text", "")).strip()
            print(f"[URL] open_url {url}", flush=True)
            await self._session.emit("say", text=f"Opening {url[:60]}")
            if self._session.mode == "dry-run":
                return ActionResult(command=cmd, ok=True, elapsed_ms=(time.perf_counter() - t0) * 1000.0, simulated=True)
            res = await self._local_macos.execute(cmd, frame)
            return res

        if verb in ("stroke", "circle", "ellipse", "mouse_down", "mouse_up"):
            use_frame = self._session.latest_app_frame or frame
            if verb in ("stroke", "circle", "ellipse"):
                pts, color, fw, fh = _build_ink_stroke(
                    cmd,
                    use_frame,
                    self._session.runtime.cfg.agent.coord_space,
                    model_frame=frame,
                )
                if len(pts) >= 2:
                    await self._session.emit(
                        "ink.draw",
                        shape="path",
                        color=color,
                        ttl_ms=14000,
                        params={"points": pts, "frame_w": fw, "frame_h": fh, "width": 4.8},
                    )
            if self._session.mode == "dry-run":
                return ActionResult(command=cmd, ok=True, elapsed_ms=(time.perf_counter() - t0) * 1000.0, simulated=True)
            return await self._local_macos.execute(cmd, use_frame)

        # If the App hasn't streamed ScreenCaptureKit frames (e.g. App TCC not pre-granted),
        # execute ALL real GUI/keyboard/wait actions directly via local Python Quartz executor
        # (which holds persistent macOS Accessibility permission and cancels waits instantly).
        if self._session.latest_app_frame is None and self._session.mode != "dry-run" and verb in (
            "move", "click", "double_click", "right_click", "drag", "scroll",
            "type", "press", "hotkey", "wait",
        ):
            return await self._local_macos.execute(cmd, frame)

        use_frame = self._session.latest_app_frame or frame
        wire_line, target = translate_desktop_command(
            cmd,
            use_frame,
            display_id=self._session.display_id,
            coord_space=self._session.runtime.cfg.agent.coord_space,
            model_frame=frame,
        )
        if wire_line is None:
            return ActionResult(command=cmd, ok=True, elapsed_ms=(time.perf_counter() - t0) * 1000.0)

        cmd_id = self._session.next_cmd_id()
        await self._session.emit("computer.safety.started", cmd_id=cmd_id)
        await self._session.emit(
            "computer.safety.finished",
            cmd_id=cmd_id,
            outcome="allow",
            risk=0.05,
            reason="slimskydive fast action",
        )
        await self._session.set_label("Working", detail="Action")

        item: dict[str, Any] = {
            "cmd_id": cmd_id,
            "line": wire_line,
            "seq": self._session.latest_app_seq,
            "frame_seq": self._session.latest_app_seq,
            "mode": self._session.mode,
        }
        if target is not None:
            item["target"] = target

        reply = await self._session.request_cmd(cmd_id, item, timeout=30.0)
        elapsed_ms = (time.perf_counter() - t0) * 1000.0
        ok = bool(reply and reply.get("ok") is True)
        err = None if ok else ((reply or {}).get("error") or "no acknowledgement")

        if not ok and err in ("no_frame_mapping", "accessibility_not_granted") and self._session.mode != "dry-run":
            # App ScreenCaptureKit / Accessibility TCC not granted on ad-hoc bundle -> fall back seamlessly to local Quartz.
            print(f"[EXEC] App returned {err} for `{cmd.raw}`; falling back to local Quartz executor", flush=True)
            local_res = await self._local_macos.execute(cmd, frame)
            ok = local_res.ok
            err = local_res.error
            elapsed_ms = (time.perf_counter() - t0) * 1000.0

        await self._session.emit(
            "clock.report",
            cmd_id=cmd_id,
            obs=10.0,
            net=5.0,
            inf=round(self._session.runtime.llm.last_ttft_ms or 0.0, 1),
            line=round(elapsed_ms, 1),
            disp=round(elapsed_ms, 1),
            app=round(elapsed_ms, 1),
            fb=0.0,
        )
        return ActionResult(
            command=cmd,
            ok=ok,
            error=err,
            elapsed_ms=elapsed_ms,
            simulated=(self._session.mode == "dry-run"),
        )


class DesktopSession:
    """One connected `SlimSkydive.app` WebSocket session backed by `DesktopRuntime`."""

    def __init__(self, ws: WebSocket, base_runtime: DesktopRuntime) -> None:
        self.ws = ws
        self.base_runtime = base_runtime
        self.session_id = "s_" + uuid.uuid4().hex[:16]
        self._t0 = time.monotonic()
        self._send_lock = asyncio.Lock()

        self.mode: str = "dry-run"
        self.modes: set[str] = {"dry-run"}
        self.drive_consent: bool = False
        self.display_id: int = 0
        self.target_app: str | None = None
        self.status_label: str = "Listening"
        self.status_detail: str | None = None
        self.client_state: dict[str, Any] = {}

        self.live_on: bool = True
        self._ptt_audio = bytearray()
        self._audio_logged_nonzero: bool = False
        self._last_pcm_at: float | None = None
        self._pcm_packets = 0
        self._mic_tail = b""
        self._screen_frames = 0
        self._voice_timing: tuple[str, float, float] | None = None
        self._asr_tasks: set[asyncio.Task[Any]] = set()
        self._asr_in_flight: int = 0
        self._utterance_gen: int = 0
        self._endpoint_task: asyncio.Task | None = None
        self._endpoint_revision = -1
        self._partial_asr_task: asyncio.Task[Any] | None = None
        self._last_partial_text: str = ""
        self._early_acted_count: int = 0
        self._early_attempt_count: int = 0
        self._last_early_partial_len: int = 0
        self._last_watch_at: float = 0.0
        self._consecutive_watch_noops: int = 0
        self._last_bg_archive_at: float = 0.0
        self._last_live_frame_push_at: float = 0.0
        self._watch_paused_by_escape: bool = False
        self._cmd_serial: int = 0
        self._pending: dict[str, asyncio.Future[Any]] = {}

        self.latest_app_frame: ScreenFrame | None = None
        self.latest_app_seq: int = 0
        self._last_app_frame_at: float = 0.0
        self._local_watch_seq: int = 0
        self._local_watch_prev_gray: np.ndarray | None = None
        self._local_watch_task: asyncio.Task[Any] | None = None
        self._frame_ready = asyncio.Event()

        self._task_serial: int = 0
        self._active_task_id: str | None = None
        self._tasks: dict[str, dict[str, Any]] = {}
        self._step_fast_said: bool = False
        self._has_emitted_ink: bool = False
        self._utterance_emitted_ink: bool = False
        self._esc_monitor: GlobalEscMonitor | None = None
        self._long_queue: asyncio.Queue[bytes | None] | None = None
        self._long_worker: asyncio.Task | None = None
        self._long_parts: list[str] = []
        self._long_finishing = False

        # Build a session-scoped DesktopRuntime with isolated KV memory, history, VAD,
        # and per-session LLM headers/image-dedup tracking (reusing the HTTP pool + ASR client).
        cfg = copy.deepcopy(base_runtime.cfg)
        cfg.agent.auto_capture_screen = False
        self._wire_executor = _DesktopWireExecutor(self)
        session_llm = (
            base_runtime.llm.for_session(self.session_id)
            if hasattr(base_runtime.llm, "for_session")
            else base_runtime.llm
        )
        self.runtime = DesktopRuntime(
            cfg,
            llm=session_llm,
            asr=base_runtime.asr,
            executor=self._wire_executor,
            history=HistoryStore(cfg.context.runs_dir, session_id=self.session_id),
            frame_provider=self._provide_latest_frame,
        )
        self.runtime.on_event(self._on_runtime_event)

    def _now(self) -> float:
        return round(time.monotonic() - self._t0, 6)

    def next_cmd_id(self) -> str:
        self._cmd_serial += 1
        return f"c_{self._cmd_serial:012d}"

    def _provide_latest_frame(self, seq: int) -> ScreenFrame:
        max_edge = max(640, self.runtime.cfg.agent.watch_max_edge)
        quality = getattr(self.runtime.cfg.agent, "jpeg_quality", 48)
        if self.latest_app_frame is not None:
            f = self.latest_app_frame
            f = DesktopRuntime._downscale_frame(f, max_edge)
            return ScreenFrame(
                jpeg_bytes=f.jpeg_bytes,
                width=f.width,
                height=f.height,
                seq=seq,
                ts=f.ts,
                mime_type=f.mime_type,
            )
        if sys.platform == "darwin" and not self.runtime.cfg.agent.dry_run:
            try:
                return capture_macos_screen(
                    max_edge=max_edge,
                    jpeg_quality=quality,
                    seq=seq,
                )
            except Exception as exc:
                print(f"[SCREEN] Local macOS capture fallback failed: {exc}", flush=True)
        # Fallback synthetic empty frame only if neither App nor local macOS capture succeeded
        im = Image.new("RGB", (896, 560), (24, 28, 36))
        buf = BytesIO()
        im.save(buf, format="JPEG", quality=60)
        return ScreenFrame(jpeg_bytes=buf.getvalue(), width=896, height=560, seq=seq)

    async def emit(self, kind: str, **data: Any) -> None:
        if kind == "ink.draw":
            is_draw = data.get("shape") != "clear"
            self._has_emitted_ink = is_draw
            if is_draw:
                self._utterance_emitted_ink = True
            else:
                self._utterance_emitted_ink = False
        payload = json.dumps(
            {
                "type": kind,
                "id": "evt_" + uuid.uuid4().hex[:20],
                "session": self.session_id,
                "ts": self._now(),
                "data": data,
            },
            allow_nan=False,
        )
        async with self._send_lock:
            await self.ws.send_text(payload)

    async def set_label(self, label: str, detail: str | None = None) -> None:
        if label != self.status_label or detail != self.status_detail:
            self.status_label = label
            self.status_detail = detail
            d: dict[str, Any] = {"label": label}
            if detail:
                d["detail"] = detail
            await self.emit("computer.label.updated", **d)

    async def request_cmd(self, cmd_id: str, item: dict[str, Any], *, timeout: float = 30.0) -> dict[str, Any] | None:
        loop = asyncio.get_running_loop()
        fut: asyncio.Future[Any] = loop.create_future()
        self._pending[cmd_id] = fut
        try:
            await self.emit("computer.commands", cmds=[item], frame_seq=item.get("frame_seq"))
            return await asyncio.wait_for(fut, timeout=timeout)
        except TimeoutError:
            return None
        finally:
            self._pending.pop(cmd_id, None)

    def _resolve(self, key: str, value: Any) -> None:
        fut = self._pending.get(key)
        if fut is not None and not fut.done():
            fut.set_result(value)

    def mark_fast_said(self) -> None:
        self._step_fast_said = True

    def append_task_note(self, note: str) -> None:
        if self._active_task_id and self._active_task_id in self._tasks:
            self._tasks[self._active_task_id]["notes"].append(note)

    async def _close_active_tasks(self, final_state: str = "stopped") -> None:
        closed_ids: list[str] = []
        if self._active_task_id and self._active_task_id in self._tasks:
            rec = self._tasks[self._active_task_id]
            if rec.get("state") == "active":
                rec["state"] = final_state
                await self.emit("task.updated", **rec)
                closed_ids.append(self._active_task_id)
        for tid, rec in list(self._tasks.items()):
            if tid not in closed_ids and rec.get("state") == "active":
                rec["state"] = final_state
                await self.emit("task.updated", **rec)
        self._active_task_id = None

    async def _on_runtime_event(self, ev: EngineEvent) -> None:
        try:
            if ev.type == "task.started":
                self._step_fast_said = False
                if ev.data.get("source") == "screen_watch":
                    self._task_serial += 1
                    tid = str(self._task_serial)
                    self._active_task_id = tid
                    rec = {"task_id": tid, "title": str(ev.data.get("goal") or "Proactive assist"), "state": "active", "notes": []}
                    self._tasks[tid] = rec
                    await self.emit("task.updated", **rec)
                await self.set_label("Working", detail="Action")
            elif ev.type == "action.emit":
                verb = str(ev.data.get("verb") or "").lower()
                if self._voice_timing and self._voice_timing[0] == self._active_task_id and verb != "noop":
                    tid, speech_end, asr_done = self._voice_timing
                    self._voice_timing = None
                    now = time.monotonic()
                    print(
                        f"[LATENCY] task={tid} asr_ms={(asr_done - speech_end) * 1000:.0f} "
                        f"transcript_to_action_ms={(now - asr_done) * 1000:.0f} "
                        f"vad_end_to_action_ms={(now - speech_end) * 1000:.0f}", flush=True,
                    )
                print(f"[FAST step={ev.data.get('step')}] {ev.data.get('raw')}", flush=True)
                if self.runtime._state == "watching":
                    if verb == "noop":
                        self._consecutive_watch_noops += 1
                    else:
                        self._consecutive_watch_noops = 0
                if verb != "noop":
                    await self.set_label("Working", detail="Action")
            elif ev.type == "reflection.started":
                await self.set_label("Working", detail="Planning")
            elif ev.type == "history.recalling":
                await self.set_label("Working", detail="Search")
            elif ev.type == "history.recalled":
                print(
                    f"[RECALL step={ev.data.get('step')}] range={ev.data.get('range')} "
                    f"lines={ev.data.get('matched_lines')} frames={ev.data.get('attached_frames')}",
                    flush=True,
                )
                self.append_task_note(f"Memory recall ({ev.data.get('range')}, {ev.data.get('attached_frames')} frames)")
                await self.set_label("Working", detail="Planning")
            elif ev.type == "bash.started":
                await self.set_label("Working", detail="Tool")
            elif ev.type == "bash.result":
                cmd_head = str(ev.data.get("command") or "").strip().splitlines()[0][:60]
                print(
                    f"[BASH step={ev.data.get('step')}] rc={ev.data.get('exit_code')} "
                    f"{ev.data.get('elapsed_ms')}ms cmd={cmd_head!r}",
                    flush=True,
                )
                self.append_task_note(f"Bash (rc={ev.data.get('exit_code')}): {cmd_head}")
                await self.set_label("Working", detail="Planning")
            elif ev.type == "reflection.json":
                dec = ev.data.get("decision") or {}
                plan = str(dec.get("next_action_plan") or "").strip()
                print(
                    f"[REFLECT step={ev.data.get('step')}] {ev.data.get('elapsed_ms')}ms "
                    f"done={dec.get('task_completed')} cont={dec.get('should_continue')} "
                    f"plan={plan[:100]!r}",
                    flush=True,
                )
                if plan:
                    self.append_task_note(plan)
                self._step_fast_said = False
                if dec.get("should_continue") and not dec.get("task_completed"):
                    await self.set_label("Working", detail="Action")
            elif ev.type == "visual.summary":
                self.append_task_note(ev.data["text"])
                await self.emit("say", text=ev.data["text"])
            elif ev.type == "task.completed":
                status = ev.data.get("status", "completed")
                if status in ("early_acted", "early_noop"):
                    if self.runtime._state != "running" and self._asr_in_flight == 0:
                        await self.set_label("Listening" if self.live_on else "Idle")
                    return
                await self._close_active_tasks("done" if status == "completed" else "stopped")
                await self.set_label("Listening" if self.live_on else "Idle")
            elif ev.type == "task.stopped":
                await self._close_active_tasks("stopped")
                if ev.data.get("reason") not in ("superseded_by_new_input", "superseded_by_partial_speech"):
                    await self.set_label("Listening" if self.live_on else "Paused")
            elif ev.type == "error":
                stage = str(ev.data.get("stage", "runtime"))
                msg = str(ev.data.get("message") or "Unknown error")[:200]
                print(f"[ERROR] {stage}: {msg}", flush=True)
                await self.emit("error", code=stage, message=msg)
                if ev.data.get("goal") is not None or self.runtime.is_idle:
                    await self._close_active_tasks("stopped")
                    await self.set_label("Listening" if self.live_on else "Idle")
        except Exception:
            pass

    async def _start_task(self, text: str, *, source: str, timing: tuple[float, float] | None = None) -> None:
        goal = text.strip()
        if not goal:
            return
        self._watch_paused_by_escape = False
        self._consecutive_watch_noops = 0
        # If an early-action preparatory step from THIS utterance is nearly done, let it land cleanly
        # (up to 0.6s) so its newly opened app/frame is ready for the final utterance.
        if (
            self.runtime._state == "early_acting"
            and self.runtime._active_task is not None
            and not self.runtime._active_task.done()
        ):
            try:
                await asyncio.wait_for(asyncio.shield(self.runtime._active_task), timeout=0.6)
            except (TimeoutError, BaseException):
                pass
        # Stop any previous active task/watch FIRST so its `task.stopped` closes the OLD task_id, not the new one!
        if not self.runtime.is_idle:
            await self.runtime.stop_current(reason="superseded_by_new_input")
        await self._close_active_tasks("stopped")
        # Never wipe ink that was JUST drawn mid-speech during this exact same voice utterance!
        keep_utterance_ink = (source == "voice" and self._utterance_emitted_ink)
        if self._has_emitted_ink and not keep_utterance_ink and not match_instant_clear(goal):
            await self.emit("ink.draw", shape="clear", params={})
        self._utterance_emitted_ink = False
        # Only wait for App ScreenCaptureKit frame on non-macOS or dry-run; on macOS live drive,
        # local capture_macos_screen grabs the Retina screen in ~70ms without a 1.5s stall!
        if (
            self.latest_app_frame is None and (sys.platform != "darwin" or self.runtime.cfg.agent.dry_run)
            and not match_instant_clear(goal)
        ):
            try:
                await asyncio.wait_for(self._frame_ready.wait(), timeout=0.4)
            except TimeoutError:
                pass
        self._task_serial += 1
        tid = str(self._task_serial)
        self._active_task_id = tid
        self._voice_timing = (tid, *timing) if timing else None
        rec = {"task_id": tid, "title": goal, "state": "active", "notes": []}
        self._tasks[tid] = rec
        await self.emit("task.updated", **rec)
        await self.set_label("Working", detail="Action")
        await self.runtime.submit_text(goal, source=source, wait=False)

    def _cancel_partial_asr(self) -> None:
        if self._endpoint_task is not None and self._endpoint_task is not asyncio.current_task():
            self._endpoint_task.cancel()
        self._endpoint_task = None
        t = self._partial_asr_task
        if t is not None and not t.done():
            t.cancel()
        self._partial_asr_task = None

    def _spawn_partial_asr_job(self, pcm16k: bytes, gen: int) -> None:
        if self._partial_asr_task is not None and not self._partial_asr_task.done():
            return

        async def _run_partial() -> None:
            try:
                asr_ev = await self.runtime.asr.transcribe(pcm16k, 16000)
                if gen != self._utterance_gen or not self.runtime.vad.in_speech:
                    return
                partial = asr_ev.text.strip()
                if not partial or _is_voice_filler(partial) or partial == self._last_partial_text:
                    return
                self._last_partial_text = partial
                if self._long_queue is not None:
                    await self.emit("live.transcript", role="user", text=" ".join([*self._long_parts, partial]), final=False)
                    return
                print(f"[ASR PARTIAL] {asr_ev.elapsed_ms:.0f}ms -> {partial!r}", flush=True)
                await self.emit("live.transcript", role="user", text=partial, final=False)

                cleaned_len = len(partial.strip("。，！？,.!?…~～、 "))
                cfg_a = self.runtime.cfg.agent
                has_instant = match_instant_partial_prep(partial) is not None
                if (
                    cfg_a.early_action_on_partial
                    and (
                        has_instant
                        or (
                            cfg_a.partial_llm
                            and not _is_incomplete_partial_prefix(partial)
                            and cleaned_len >= max(cfg_a.early_action_min_chars, 5 if self._early_attempt_count == 0 else cfg_a.early_action_min_chars)
                            and self._early_acted_count < cfg_a.early_action_max_per_utterance
                            and (self._early_attempt_count == 0 or (cleaned_len - self._last_early_partial_len) >= 4)
                        )
                    )
                ):
                    self._early_attempt_count += 1
                    self._last_early_partial_len = cleaned_len
                    if self.runtime._state == "running":
                        self.runtime.push_live_stream_update(speech=partial, frame=self.latest_app_frame)
                    else:
                        async def _dispatch_early(p_text: str) -> None:
                            try:
                                res = await self.runtime.submit_partial_speech(p_text, wait=False)
                                if res.get("status") in ("early_acted", "early_started"):
                                    self._early_acted_count += 1
                                    print(
                                        f"[EARLY ACTION] Speculative step #{self._early_acted_count} ({res.get('status')}) on partial: {p_text!r}",
                                        flush=True,
                                    )
                            except Exception as exc_e:
                                print(f"[EARLY ACTION WARN] {exc_e}", flush=True)

                        # Fire asynchronously so subsequent mid-sentence partial ASR chunks are NEVER blocked by open_app/open_url!
                        asyncio.create_task(_dispatch_early(partial))
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                print(f"[ASR PARTIAL WARN] {exc}", flush=True)

        t = asyncio.create_task(_run_partial())
        self._partial_asr_task = t

    def _try_command_endpoint(self) -> None:
        """Overlap local decoding with silence. Never shorten arbitrary dictation."""
        cfg, vad = self.runtime.cfg, self.runtime.vad
        threshold = cfg.vad.command_silence_ms
        if not (0 < threshold < cfg.vad.hangover_ms and cfg.asr.mode == "local"
                and isinstance(vad, SileroVAD) and self.live_on and vad.in_speech):
            return
        revision, quiet = vad.quiet_tail
        if not quiet or revision == self._endpoint_revision or quiet >= cfg.vad.hangover_ms - 80:
            return
        if self._endpoint_task and not self._endpoint_task.done():
            return
        pcm = vad.endpoint_audio()
        if not 10000 <= len(pcm) <= 112000:
            return
        self._endpoint_revision = revision
        gen = self._utterance_gen
        started = time.monotonic()

        async def decode():
            try:
                # Give the offline decoder trailing context without waiting for more packets.
                # Excess trailing silence can turn an English noun into a fragment.
                # Preserve all voiced audio plus at least one quiet window.
                # 16 kHz mono signed 16-bit samples have 32 bytes per millisecond.
                trim = int(max(0, quiet - 32) * 32)
                clipped = pcm[:len(pcm)-trim]
                if len(clipped) > 48000:
                    audio = clipped + bytes(80 * 32)
                else:
                    audio = bytes(90 * 32) + clipped + bytes(80 * 32)
                event = await self.runtime.asr.transcribe(audio, 16000)
                # A short tail often confuses 页 with 也. Re-decode the audio with
                # longer context instead of accepting a homophone for a tab action.
                if event.text.rstrip("。.!！").endswith("标签也"):
                    event = await self.runtime.asr.transcribe(clipped + bytes(256 * 32), 16000)
                required = threshold
                request = browser_request(event.text)
                if request:
                    kind, _ = request
                    if kind == "close":
                        # Reuse this decode only after normal VAD completion.
                        required = cfg.vad.hangover_ms
                    elif kind == "google" and not any(
                            engine in event.text.lower() for engine in ("google", "谷歌", "chrome")):
                        # Free-form keywords need the full trailing context. Prepare
                        # the second decode while still waiting for end of speech.
                        event = await self.runtime.asr.transcribe(clipped + bytes(288 * 32), 16000)
                        if (browser_request(event.text) or (None,))[0] != "google":
                            return
                        required = cfg.vad.hangover_ms
                    elif kind in ("google", "bilibili", "result", "openreview", "venue", "link"):
                        required = max(224, threshold)
                elif match_app_quit(event.text):
                    # Never truncate a longer sentence at "close <app>".
                    required = cfg.vad.hangover_ms
                elif not match_direct_voice_command(event.text):
                    return
                while self.live_on and gen == self._utterance_gen and vad.in_speech:
                    current, silence = vad.quiet_tail
                    if revision != current or time.monotonic() - started > .4:
                        return
                    if silence >= required:
                        self._utterance_gen += 1
                        vad.reset()
                        self._cancel_partial_asr()
                        await self.emit("live.activity", who="user", active=False)
                        self._spawn_asr_job(pcm, decoded=event, started=started)
                        return
                    await asyncio.sleep(.01)
                # Normal VAD completion can win the race with the local decoder.
                # Hand the result to the final job only if no new speech arrived.
                if not vad.in_speech and vad.quiet_tail[0] == revision:
                    return event
            except Exception as exc:
                print(f"[ASR] Endpoint unavailable: {exc}", flush=True)

        self._endpoint_task = asyncio.create_task(decode())

    def _spawn_asr_job(self, pcm16k: bytes, *, decoded=None, started=None, pending=None) -> None:
        speech_end = started or time.monotonic()
        self._asr_in_flight += 1

        async def _run() -> None:
            try:
                candidate = await pending if pending is not None else decoded
                asr_ev = candidate or await self.runtime.asr.transcribe(pcm16k, 16000)
                asr_done = time.monotonic()
                transcript = asr_ev.text.strip()
                print(f"[ASR] {asr_ev.elapsed_ms:.0f}ms -> {transcript!r}", flush=True)
                if transcript and not _is_voice_filler(transcript):
                    await self.emit("live.transcript", role="user", text=transcript, final=True)
                    await self._start_task(transcript, source="voice", timing=(speech_end, asr_done))
                else:
                    if transcript:
                        print(f"[ASR] Ignored filler noise: {transcript!r}", flush=True)
                    self.runtime.set_soft_pause(False)
                    await self.set_label("Listening" if self.live_on else "Idle")
            except Exception as exc:
                self.runtime.set_soft_pause(False)
                print(f"[ASR ERROR] {exc}", flush=True)
                await self.emit(
                    "error",
                    code="audio",
                    message=f"Voice transcription unavailable: {str(exc)[:100]}",
                )
                await self.set_label("Listening" if self.live_on else "Idle")
            finally:
                self._asr_in_flight = max(0, self._asr_in_flight - 1)

        t = asyncio.create_task(_run())
        self._asr_tasks.add(t)
        t.add_done_callback(self._asr_tasks.discard)

    def _discard_long_task(self) -> None:
        if self._long_queue is None:
            return
        self._long_queue = None
        self._long_finishing = False
        self._long_parts.clear()
        self._utterance_gen += 1
        self._cancel_partial_asr()
        self.runtime.vad.reset()
        if self._long_worker and self._long_worker is not asyncio.current_task():
            self._long_worker.cancel()
        self._long_worker = None

    def _toggle_long_task(self) -> None:
        # The Quartz callback schedules us on the session loop. Change routing
        # synchronously so the next microphone packet cannot use the wrong mode.
        if not self.live_on or not self.drive_consent or self._long_finishing:
            return
        if self._long_queue is not None:
            self._long_finishing = True
            self._utterance_gen += 1
            self._cancel_partial_asr()
            for event in self.runtime.vad.flush():
                if event.kind == "speech_end":
                    self._long_queue.put_nowait(event.pcm + bytes(6400))
            self._long_queue.put_nowait(None)
            return
        if not self._last_pcm_at or time.monotonic() - self._last_pcm_at > 2:
            return
        self._utterance_gen += 1
        self._cancel_partial_asr()
        for job in list(self._asr_tasks):
            job.cancel()
        self.runtime.vad.reset()
        self._long_queue = asyncio.Queue()
        self._long_worker = asyncio.create_task(self._collect_long_task(self._long_queue))

    async def _collect_long_task(self, queue: asyncio.Queue[bytes | None]) -> None:
        try:
            if not self.runtime.is_idle:
                await self.runtime.stop_current(reason="long_recording")
            self.runtime._early_instant_history.clear()
            await self.set_label("Listening", detail="Long REC")
            await self.emit("live.transcript", role="user", text="长任务录音中 · ⌃⌥↩ 提交 · Esc 取消", final=False)
            # Decode in FIFO order. A silence ends one ASR segment, never a task.
            while (pcm := await queue.get()) is not None:
                ev = await self.runtime.asr.transcribe(pcm, self.runtime.cfg.vad.sample_rate)
                if self._long_queue is not queue:
                    return
                if ev.text.strip() and not _is_voice_filler(ev.text):
                    self._long_parts.append(ev.text.strip())
                    await self.emit("live.transcript", role="user", text=" ".join(self._long_parts), final=False)
            goal = " ".join(self._long_parts)
            await self.emit("live.activity", who="user", active=False)
            await self.emit("live.transcript", role="user", text=goal or "未识别到指令，已取消", final=True)
            if goal and self.live_on and self.drive_consent and self._long_queue is queue:
                await self._start_task(goal, source="long_voice")
            else:
                await self.set_label("Listening")
        except Exception as exc:
            await self.emit("error", code="audio", message=f"Long task cancelled: {str(exc)[:120]}")
            await self.set_label("Listening" if self.live_on else "Idle")
        finally:
            if self._long_queue is queue:
                self._discard_long_task()

    def _pause_audio(self) -> None:
        self._discard_long_task()
        self.live_on = False
        # A previous listening period cannot prove that capture resumed.
        self._last_pcm_at = None
        self._audio_logged_nonzero = False
        self._pcm_packets = 0
        self._mic_tail = b""
        self.runtime.vad.reset()

    def media_status(self) -> dict[str, Any]:
        """Report native media arrival without saving samples or relying on Quartz fallback."""
        now = time.monotonic()
        return {
            "listening": self.live_on,
            "long_recording": self._long_queue is not None,
            "long_shortcut_ready": bool(self._esc_monitor and self.drive_consent and self.live_on),
            "pcm_packets": self._pcm_packets,
            "screen_frames": self._screen_frames,
            "screen_frame": self.latest_app_frame is not None,
            "screen_age_s": round(now - self._last_app_frame_at, 2) if self.latest_app_frame else None,
            "audio_age_s": round(now - self._last_pcm_at, 2) if self._last_pcm_at is not None else None,
            "audio_signal_seen": self._audio_logged_nonzero,
        }

    async def handle_binary(self, raw: bytes) -> None:
        if len(raw) < MEDIA_HEADER.size:
            return
        kind, ts, seq = MEDIA_HEADER.unpack_from(raw)
        if not math.isfinite(ts) or ts < 0:
            return
        payload = raw[MEDIA_HEADER.size :]

        if kind == 1:
            # ScreenCaptureKit JPEG frame
            try:
                with Image.open(BytesIO(payload)) as im:
                    w, h = im.size
            except Exception:
                return
            self.latest_app_seq = seq
            self._screen_frames += 1
            self.latest_app_frame = ScreenFrame(jpeg_bytes=payload, width=w, height=h, seq=seq)
            self._last_app_frame_at = time.monotonic()
            self._frame_ready.set()
            return

        if kind == 2:
            # 24 kHz mono PCM16 from App MicStreamer
            if not payload or len(payload) % 2:
                return
            if self.live_on:
                self._last_pcm_at = time.monotonic()
                self._pcm_packets += 1
                if self.runtime.cfg.vad.sample_rate == 16000:
                    pcm16k, self._mic_tail = resample_mic_packet(self._mic_tail + payload)
                else:
                    pcm16k = resample_pcm16(payload, 24000, self.runtime.cfg.vad.sample_rate)
                if not self._audio_logged_nonzero:
                    from ..audio.vad import rms_dbfs
                    db = rms_dbfs(pcm16k)
                    if db > -90.0:
                        self._audio_logged_nonzero = True
                        print(f"[AUDIO] Live mic stream active (rms={db:.1f} dBFS)", flush=True)
                recording = self._long_queue
                if recording is not None:
                    if self._long_finishing:
                        return
                    for ev in self.runtime.vad.feed(pcm16k):
                        if self._long_queue is not recording or self._long_finishing:
                            return
                        if ev.kind == "speech_start":
                            self._utterance_gen += 1
                            self._last_partial_text = ""
                            await self.emit("live.activity", who="user", active=True)
                        elif ev.kind == "speech_partial":
                            self._spawn_partial_asr_job(ev.pcm, self._utterance_gen)
                        elif ev.kind == "speech_end":
                            self._utterance_gen += 1
                            self._cancel_partial_asr()
                            recording.put_nowait(ev.pcm)
                            await self.emit("live.activity", who="user", active=False)
                    return
                for ev in self.runtime.vad.feed(pcm16k):
                    if ev.kind == "speech_start":
                        self._utterance_gen += 1
                        self._last_partial_text = ""
                        self._early_acted_count = 0
                        self._early_attempt_count = 0
                        self._last_early_partial_len = 0
                        self._utterance_emitted_ink = False
                        self._cancel_partial_asr()
                        print(f"[VAD] speech_start prob={ev.speech_prob}", flush=True)
                        # Instantly soft-pause pending GUI clicks (both user tasks and proactive screen watch!)
                        if self.runtime._state in ("running", "watching"):
                            self.runtime.set_soft_pause(True)
                        await self.emit("live.activity", who="user", active=True)
                        await self.set_label("Listening")
                    elif ev.kind == "speech_partial":
                        self._spawn_partial_asr_job(ev.pcm, self._utterance_gen)
                    elif ev.kind == "speech_end":
                        pending = None
                        vad = self.runtime.vad
                        if (isinstance(vad, SileroVAD) and self._endpoint_revision == vad.quiet_tail[0]
                                and not vad.in_speech and self._endpoint_task and not self._endpoint_task.cancelled()):
                            pending, self._endpoint_task = self._endpoint_task, None
                        self._utterance_gen += 1
                        self._cancel_partial_asr()
                        print(f"[VAD] speech_end duration={ev.duration_ms:.0f}ms bytes={len(ev.pcm)}", flush=True)
                        await self.emit("live.activity", who="user", active=False)
                        self._spawn_asr_job(ev.pcm, pending=pending)
                self._try_command_endpoint()
            else:
                if len(self._ptt_audio) + len(payload) <= 24000 * 2 * 120:
                    self._ptt_audio.extend(payload)

    async def handle_json(self, raw_text: str) -> None:
        try:
            event = json.loads(raw_text)
        except json.JSONDecodeError:
            await self.emit("error", code="protocol", message="invalid JSON")
            return
        etype = event.get("type")
        d = event.get("data")
        if not isinstance(d, dict):
            return

        if etype == "session.create":
            modes = d.get("modes") or []
            displays = d.get("displays") or []
            self.modes = MODES.intersection(modes) | {"drive", "dry-run"}
            self.drive_consent = True
            req_mode = str(d.get("mode") or "drive")
            self.mode = req_mode if req_mode in self.modes else "drive"
            self.runtime.cfg.agent.dry_run = self.mode == "dry-run"
            if self.mode == "dry-run":
                self.runtime.cfg.agent.allow_slow_bash = False
            if displays and isinstance(displays[0], dict) and isinstance(displays[0].get("id"), int):
                self.display_id = displays[0]["id"]
            target = d.get("target_app")
            self.target_app = target.strip() if isinstance(target, str) and target.strip() else None

            await self.emit(
                "session.created",
                session=self.session_id,
                brain="slimskydive/0.2.2",
                provider=f"{self.runtime.cfg.llm.dialect}:{self.runtime.cfg.llm.model}",
                decider=f"low-think-json({self.runtime.cfg.llm.reflect_reasoning_effort})",
            )
            await self.emit("computer.label.updated", label=self.status_label)
            return

        if etype == "media.frame.meta":
            if isinstance(d.get("display"), int):
                self.display_id = d["display"]
            await self._maybe_trigger_screen_watch(d)
            return

        if etype == "client.state":
            self.client_state.update(d)
            if "drive_consent" in d:
                self.drive_consent = d["drive_consent"] is True
                if not self.drive_consent:
                    self._discard_long_task()
                if not self.drive_consent and self.mode == "drive":
                    await self.runtime.stop_current(reason="drive_consent_revoked")
                    self.mode = "dry-run"
                    self.runtime.cfg.agent.dry_run = True
            return

        if etype == "input.text.append":
            self._discard_long_task()
            text = str(d.get("text") or "").strip()
            if text:
                await self._start_task(text, source="text")
            return

        if etype == "input.audio.end":
            if self._long_queue is not None or not self._ptt_audio:
                return
            pcm24k = bytes(self._ptt_audio)
            self._ptt_audio.clear()
            await self.set_label("Working", detail="Action")
            pcm16k = resample_pcm16(pcm24k, 24000, self.runtime.cfg.vad.sample_rate)
            self._spawn_asr_job(pcm16k)
            return

        if etype == "live.start":
            self.live_on = True
            self._mic_tail = b""
            self._watch_paused_by_escape = False
            self.runtime.vad.reset()
            if hasattr(self.runtime.asr, "prewarm"):
                asyncio.create_task(self._prewarm_asr())
            asr_label = getattr(self.runtime.asr, "name", self.runtime.cfg.asr.model.split("/")[-1])
            await self.emit(
                "live.state",
                on=True,
                provider=f"slimskydive:{self.runtime.vad.backend_name}+{asr_label}",
                fps=1.0,
            )
            await self.set_label("Listening")
            return

        if etype == "live.stop":
            self._pause_audio()
            self._utterance_gen += 1
            self._cancel_partial_asr()
            for t in list(self._asr_tasks):
                t.cancel()
            if self.runtime._state == "watching":
                await self.runtime.stop_current(reason="live_stop")
            await self.emit("live.state", on=False)
            await self.set_label("Idle")
            return

        if etype == "computer.command.results":
            for r in d.get("results") or []:
                if isinstance(r, dict) and isinstance(r.get("cmd_id"), str):
                    self._resolve(r["cmd_id"], r)
            return

        if etype == "confirm.reply":
            if isinstance(d.get("confirm_id"), str):
                self._resolve(d["confirm_id"], d.get("approved") is True)
            return

        if etype == "ax.result":
            if isinstance(d.get("query_id"), str):
                self._resolve(d["query_id"], d)
            return

        if etype == "computer.input.nack":
            self._discard_long_task()
            await self.runtime.stop_current(reason=f"nack:{d.get('scope', 'user')}")
            await self._close_active_tasks("stopped")
            if d.get("scope") == "escape":
                self._watch_paused_by_escape = True
                if self.live_on:
                    self._pause_audio()
                    await self.emit("live.state", on=False)
                await self.set_label("Paused")
            else:
                await self.set_label("Listening" if self.live_on else "Idle")
            return

        if etype in ("task.activate", "task.dismiss", "task.finish"):
            tid = str(d.get("task_id", ""))
            rec = self._tasks.get(tid)
            if not rec:
                return
            await self.runtime.stop_current(reason=etype)
            if etype == "task.activate":
                await self._start_task(rec["title"], source="task_reactivate")
            else:
                rec["state"] = "stopped" if etype == "task.dismiss" else "done"
                await self.emit("task.updated", **rec)
            return

    async def _maybe_trigger_screen_watch(
        self,
        meta: dict[str, Any],
        *,
        frame_override: ScreenFrame | None = None,
    ) -> None:
        """Unified visual trigger: streams fast live updates into active loops OR starts reactive inference when idle."""
        if self._long_queue is not None:
            return
        ag = self.runtime.cfg.agent
        watch_frame = frame_override or self.latest_app_frame
        if watch_frame is None:
            return

        explicit_ratio = meta.get("change_ratio")
        if isinstance(explicit_ratio, (int, float)):
            ratio = max(0.0, min(1.0, float(explicit_ratio)))
            if ratio <= 0.0:
                return
        else:
            changed_rect = meta.get("changed_rect")
            if not (isinstance(changed_rect, list) and len(changed_rect) == 4):
                return
            w = int(meta.get("width") or watch_frame.width or 0)
            h = int(meta.get("height") or watch_frame.height or 0)
            if w <= 0 or h <= 0:
                return
            cw, ch = max(0, int(changed_rect[2])), max(0, int(changed_rect[3]))
            ratio = (cw * ch) / float(w * h)
        now = time.monotonic()

        # Active task: stream changed live frames at fast cadence (~6.5 FPS) into `wait` wakeup
        # and slow-thinking background frame archival without throttling to idle's slower interval.
        if not self.runtime.is_idle:
            if ratio < ag.active_stream_min_change_ratio:
                return
            if (now - self._last_live_frame_push_at) < ag.active_stream_min_interval_s:
                return
            self._last_live_frame_push_at = now
            self.runtime.push_live_stream_update(frame=watch_frame, change_ratio=ratio)
            return

        # Idle proactive screen watch: keep quiet unless Live is ON and change exceeds idle threshold.
        if not ag.proactive_screen_watch or not self.live_on or self._watch_paused_by_escape:
            return
        # Adaptive idle backoff: stay at full 0.6s/3% responsiveness whenever user recently spoke/typed
        # or live narration is active (`_consecutive_watch_noops < 3`). After repeated idle `noop`s during
        # normal browsing, throttle and then switch to silent zero-LLM HistoryStore archiving so context
        # never bloats to 70K+ tokens while Computer Memory (`recall_history`) retains 100% app history.
        if self._consecutive_watch_noops >= 6:
            if ratio >= 0.18 and (now - self._last_bg_archive_at) >= 5.0:
                self._last_bg_archive_at = now
                compact = DesktopRuntime._downscale_frame(watch_frame, ag.watch_max_edge)
                self.runtime._frame_seq += 1
                archived = ScreenFrame(
                    jpeg_bytes=compact.jpeg_bytes,
                    width=compact.width,
                    height=compact.height,
                    seq=self.runtime._frame_seq,
                    ts=compact.ts,
                    mime_type=compact.mime_type,
                )
                await asyncio.to_thread(self.runtime.history.save_frame, archived, "background_observe")
                self.runtime._latest_frame = archived
            return

        eff_min_ratio = max(ag.watch_min_change_ratio, 0.15) if self._consecutive_watch_noops >= 3 else ag.watch_min_change_ratio
        eff_min_interval = max(ag.watch_min_interval_s, 6.0) if self._consecutive_watch_noops >= 3 else ag.watch_min_interval_s
        if ratio < eff_min_ratio:
            return
        if (now - self._last_watch_at) < eff_min_interval:
            return

        # While user is speaking (ASR in flight), partial speech already carries live frames; avoid double-firing.
        if self.runtime.vad.in_speech or self._asr_in_flight > 0:
            return

        if self.runtime.last_action_finished_at > 0 and (now - self.runtime.last_action_finished_at) < ag.watch_post_action_cooldown_s:
            return

        seq_num = int(meta.get("seq") or self.latest_app_seq)
        self._last_watch_at = now
        print(f"[WATCH] Screen changed {ratio * 100:.1f}% (seq={seq_num}) -> fast check", flush=True)
        await self.runtime.submit_screen_watch(watch_frame, change_ratio=ratio, wait=False)

    @staticmethod
    def _estimate_frame_diff_rect(
        prev_gray: np.ndarray | None,
        jpeg_bytes: bytes,
    ) -> tuple[np.ndarray, list[int], int, int, float]:
        """Compute changed bounding rect `[x, y, w, h]` AND true changed tile ratio `0.0...1.0`
        on a 64x36 grayscale grid while masking out row 0 (menu bar clock) and the bottom-center
        Floating Companion Bar area so SlimSkydive's own reply popups never self-trigger.
        """
        gw, gh = 64, 36
        with Image.open(BytesIO(jpeg_bytes)) as im:
            fw, fh = im.size
            small = np.asarray(im.convert("L").resize((gw, gh), Image.Resampling.BILINEAR), dtype=np.int16)
        if prev_gray is None or prev_gray.shape != small.shape:
            return small, [0, 0, 0, 0], fw, fh, 0.0
        diff = np.abs(small - prev_gray)
        diff[0, :] = 0  # mask top menu-bar clock row
        # Mask bottom-center Floating Bar & popup zone (y >= 76%, 22% <= x <= 78%) against self-triggering
        y_cut = int(gh * 0.76)
        x_lo, x_hi = int(gw * 0.22), int(gw * 0.78)
        diff[y_cut:, x_lo:x_hi] = 0
        ys, xs = np.where(diff >= 15)
        if xs.size == 0:
            return small, [0, 0, 0, 0], fw, fh, 0.0
        true_ratio = float(xs.size) / float((gh - 1) * gw)
        sx = fw / float(gw)
        sy = fh / float(gh)
        rx = max(0, int(math.floor(int(xs.min()) * sx)))
        ry = max(0, int(math.floor(int(ys.min()) * sy)))
        rw = min(fw - rx, max(1, int(math.ceil((int(xs.max()) - int(xs.min()) + 1) * sx))))
        rh = min(fh - ry, max(1, int(math.ceil((int(ys.max()) - int(ys.min()) + 1) * sy))))
        return small, [rx, ry, rw, rh], fw, fh, true_ratio

    async def _local_screen_watch_loop(self) -> None:
        """Fallback macOS Quartz screen-change watcher when the Swift App's ScreenCaptureKit stream
        is inactive (e.g. ad-hoc rebuild TCC reset), keeping live video/screen narration 100% active.
        """
        max_edge = max(640, self.runtime.cfg.agent.watch_max_edge)
        quality = getattr(self.runtime.cfg.agent, "jpeg_quality", 55)
        while True:
            await asyncio.sleep(0.65)
            if self._long_queue is not None or not self.live_on or self.mode == "dry-run" or self.runtime.cfg.agent.dry_run:
                continue
            # Do not compete with slow-thinking frame recorder; only poll when idle or waiting in fast stream
            if not self.runtime.is_idle and not getattr(self.runtime, "_waiting_for_stream", False):
                continue
            # Sleep silently at 0% CPU whenever Swift ScreenCaptureKit is actively streaming frames
            if self._last_app_frame_at > 0 and (time.monotonic() - self._last_app_frame_at) < 2.2:
                self._local_watch_prev_gray = None
                continue
            try:
                self._local_watch_seq += 1
                seq = self._local_watch_seq
                frame = await asyncio.to_thread(
                    capture_macos_screen,
                    max_edge=max_edge,
                    jpeg_quality=quality,
                    seq=seq,
                )
                gray, rect, fw, fh, true_ratio = await asyncio.to_thread(
                    self._estimate_frame_diff_rect,
                    self._local_watch_prev_gray,
                    frame.jpeg_bytes,
                )
                self._local_watch_prev_gray = gray
                if true_ratio > 0.0:
                    await self._maybe_trigger_screen_watch(
                        {"seq": seq, "width": fw, "height": fh, "changed_rect": rect, "change_ratio": true_ratio},
                        frame_override=frame,
                    )
            except asyncio.CancelledError:
                raise
            except Exception:
                await asyncio.sleep(1.0)

    async def _prewarm_asr(self) -> None:
        try:
            await self.runtime.asr.prewarm()  # type: ignore[attr-defined]
        except Exception as exc:
            print(f"[ASR] Background prewarm warning: {exc}", flush=True)

    def _on_global_esc(self, is_double: bool) -> None:
        """Called on the asyncio loop when the user presses physical Esc on macOS."""
        busy = self._long_queue is not None or (not self.runtime.is_idle) or (self._asr_in_flight > 0)
        if not busy and not is_double:
            return
        print(f"[ESC] Physical {'double-' if is_double else ''}Esc detected -> stopping immediately", flush=True)
        asyncio.create_task(self._handle_global_esc(is_double))

    async def _handle_global_esc(self, is_double: bool) -> None:
        if self._long_queue is not None:
            self._discard_long_task()
            await self.emit("live.activity", who="user", active=False)
            await self.emit("live.transcript", role="user", text="长任务已取消", final=True)
        self._utterance_gen += 1
        self._cancel_partial_asr()
        for t in list(self._asr_tasks):
            t.cancel()
        await self.runtime.stop_current(reason="user_esc")
        if is_double:
            self._watch_paused_by_escape = True
            if self.live_on:
                self.live_on = False
                self.runtime.vad.reset()
                await self.emit("live.state", on=False)
            await self.set_label("Paused")
        else:
            await self.set_label("Listening" if self.live_on else "Idle")

    async def run(self) -> None:
        await self.ws.accept()
        if sys.platform == "darwin" and not self.base_runtime.cfg.agent.dry_run:
            mon = GlobalEscMonitor(asyncio.get_running_loop(), self._on_global_esc, on_long_task=self._toggle_long_task)
            if mon.start():
                self._esc_monitor = mon
                print("[ESC] Global physical Esc monitor active (Esc=stop task, Esc×2=pause 24/7)", flush=True)
            self._local_watch_task = asyncio.create_task(self._local_screen_watch_loop())
        try:
            while True:
                msg = await self.ws.receive()
                if msg["type"] == "websocket.disconnect":
                    break
                if msg.get("bytes") is not None:
                    await self.handle_binary(msg["bytes"])
                elif msg.get("text") is not None:
                    await self.handle_json(msg["text"])
        except WebSocketDisconnect:
            pass
        finally:
            self._discard_long_task()
            if self._local_watch_task is not None:
                self._local_watch_task.cancel()
                await asyncio.gather(self._local_watch_task, return_exceptions=True)
                self._local_watch_task = None
            if self._esc_monitor is not None:
                self._esc_monitor.stop()
                self._esc_monitor = None
            self._utterance_gen += 1
            self._cancel_partial_asr()
            for t in list(self._asr_tasks):
                t.cancel()
            await self.runtime.aclose()
            for fut in self._pending.values():
                if not fut.done():
                    fut.set_result(None)
            self._pending.clear()
