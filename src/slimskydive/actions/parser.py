"""Streaming line-by-line parser for computer-use commands (0..1000 normalized grid)."""
from __future__ import annotations

import json
import math
import re
import shlex

from ..types import ActionCommand

_STRING_VERBS = {"say", "reply", "answer", "popup", "speak", "type", "open_app", "open_url", "done", "escalate", "plan"}
_PREFIX_RE = re.compile(r"^(?:[-*•>]+\s*|\d+[.)]\s+|`+)")
_DSML_INVOKE_RE = re.compile(r'^<[｜|]DSML[｜|]\s*invoke\s+name=["\']([A-Za-z_]+)["\']\s*>?\s*')
_DSML_CLOSE_RE = re.compile(r"</?[｜|]DSML[｜|][^>]*>")


_OVERLAY_ALIASES = {
    "draw": "pen", "ink_pen": "pen", "line": "pen", "polyline": "pen", "curve": "pen",
    "highlight": "marker", "ink_marker": "marker",
    "annotate": "label", "subtitle": "caption",
    "clear_ink": "clear", "clear_overlay": "clear", "clear_draw": "clear",
}
_OVERLAY_OPTIONS = {
    "pen": {"color", "width", "ttl"},
    "marker": {"color", "width", "ttl"},
    "label": {"color", "bg", "ttl"},
    "caption": {"ttl"},
    "clear": set(),
}
_INK_COLORS = {
    "coral", "amber", "sky", "mint", "violet", "white", "ink",
    "red", "crimson", "maroon", "yellow", "blue", "green", "lime", "purple",
    "pink", "magenta", "orange", "peach", "gold", "emerald", "rose",
    "cyan", "teal", "indigo", "navy", "brown", "chocolate", "tan", "beige", "cream",
    "gray", "grey", "silver", "black",
}


def _clamp(raw: str) -> int:
    cleaned = raw.strip().strip("(),[]")
    return max(0, min(10_000, int(round(float(cleaned)))))


def _parse_xy(raw_x: str, raw_y: str) -> tuple[int, int]:
    sx = raw_x.strip().strip("(),[]")
    sy = raw_y.strip().strip("(),[]")
    fx, fy = float(sx), float(sy)
    # Handle 0..1 fractional coordinates if a model emits decimals like `0.52 0.38`
    if "." in sx and "." in sy and 0.0 <= fx <= 1.0 and 0.0 <= fy <= 1.0:
        fx *= 1000.0
        fy *= 1000.0
    return max(0, min(10_000, int(round(fx)))), max(0, min(10_000, int(round(fy))))


def _clean_line(raw: str) -> str:
    s = raw.strip()
    if "<｜DSML｜" in s or "<|DSML|" in s:
        s = _DSML_INVOKE_RE.sub(r"\1 ", s)
        s = _DSML_CLOSE_RE.sub("", s).strip()
    for a, b in (("“", '"'), ("”", '"'), ("„", '"'), ("‘", "'"), ("’", "'")):
        s = s.replace(a, b)
    s = _PREFIX_RE.sub("", s).strip()
    while s.endswith("`"):
        s = s[:-1].strip()
    return s


def _unquote(s: str) -> str:
    t = s.strip()
    if len(t) >= 2 and t[0] == t[-1] and t[0] in ('"', "'"):
        inner = t[1:-1]
        return (
            inner.replace('\\"', '"')
            .replace("\\'", "'")
            .replace("\\n", "\n")
            .replace("\\t", "\t")
            .replace("\\\\", "\\")
        )
    return t


def _strip_inline_comment(body: str) -> str:
    """Strip trailing `# ...` comments outside quoted strings (preserving `#RRGGBB` hex colors)."""
    in_quote: str | None = None
    for idx, ch in enumerate(body):
        if in_quote:
            if ch == in_quote and (idx == 0 or body[idx - 1] != "\\"):
                in_quote = None
            continue
        if ch in ('"', "'"):
            in_quote = ch
        elif ch == "#" and (idx == 0 or body[idx - 1].isspace()):
            return body[:idx].rstrip()
    return body


def _parse_overlay_options(body: str, allowed: set[str]) -> tuple[str, dict] | None:
    """Peel trailing key=value overlay options from the right (stops at closing quotes)."""
    body = _strip_inline_comment(body)
    args: dict = {}
    while body and not body.endswith(('"', "'")):
        pieces = body.rsplit(None, 1)
        key, sep, value = pieces[-1].partition("=")
        key = key.lower()
        if not sep or key not in allowed:
            break
        if len(pieces) < 2 or key in args:
            return None
        body = pieces[0]
        if key == "color":
            if value.lower() in _INK_COLORS:
                value = value.lower()
            elif not re.fullmatch(r"#[0-9a-fA-F]{6}", value):
                return None
            args[key] = value
        elif key == "width":
            raw_w = value.lower().removesuffix("px")
            width = float(raw_w)
            if not math.isfinite(width) or width <= 0:
                return None
            args[key] = width
        elif key == "ttl":
            raw_t = value.lower().removesuffix("ms")
            ttl = int(round(float(raw_t)))
            if ttl < 0:
                return None
            args[key] = ttl
        elif key == "bg":
            if value.lower() not in ("on", "off"):
                return None
            args[key] = value.lower() == "on"
    return body, args


def _sample_overlay_shape(verb: str, body: str, line: str) -> ActionCommand | None:
    """If a model emits `circle`/`ellipse` WITH overlay options (`color=`/`width=`/`ttl=`),
    convert it into a smooth closed `pen`/`marker` overlay polyline so it renders on the
    transparent GPU canvas instead of dragging the OS mouse or getting dropped."""
    parsed = _parse_overlay_options(body, {"color", "width", "ttl"})
    if parsed is None:
        return None
    coord_body, opts = parsed
    if not opts:
        return None
    raw_tokens = [p for tok in coord_body.split() for p in re.split(r"[,;]+", tok) if p.strip().strip("()[]")]
    nums: list[str] = []
    for tok in raw_tokens:
        t = tok.strip().strip("()[]")
        if "=" in t:
            k, v = t.split("=", 1)
            if k.lower() in ("cx", "cy", "x", "y", "r", "rx", "ry", "angle", "deg", "segments", "segs"):
                t = v.strip().strip("()[]")
        if t:
            nums.append(t)
    if verb == "circle" and len(nums) >= 3:
        cx, cy = _parse_xy(nums[0], nums[1])
        r = max(2, min(2000, int(round(float(nums[2].strip("()[]"))))))
        segs = max(12, min(48, int(round(float(nums[3].strip("()[]")))))) if len(nums) >= 4 else 24
        pts = [
            [int(round(cx + r * math.cos(2.0 * math.pi * i / segs))), int(round(cy + r * math.sin(2.0 * math.pi * i / segs)))]
            for i in range(segs + 1)
        ]
    elif verb == "ellipse" and len(nums) >= 4:
        cx, cy = _parse_xy(nums[0], nums[1])
        rx = max(2, min(2000, int(round(float(nums[2].strip("()[]"))))))
        ry = max(2, min(2000, int(round(float(nums[3].strip("()[]"))))))
        angle = float(nums[4].strip("()[]")) if len(nums) >= 5 else 0.0
        segs = max(12, min(48, int(round(float(nums[5].strip("()[]")))))) if len(nums) >= 6 else 24
        rad = math.radians(angle)
        ca, sa = math.cos(rad), math.sin(rad)
        pts = []
        for i in range(segs + 1):
            theta = 2.0 * math.pi * i / segs
            lx, ly = rx * math.cos(theta), ry * math.sin(theta)
            pts.append([int(round(cx + lx * ca - ly * sa)), int(round(cy + lx * sa + ly * ca))])
    else:
        return None
    target_verb = "marker" if float(opts.get("width", 0.0)) >= 14.0 else "pen"
    opts["points"] = pts
    return ActionCommand(verb=target_verb, args=opts, raw=line)


def _parse_overlay(verb: str, body: str, line: str) -> ActionCommand | None:
    if verb == "clear":
        return ActionCommand(verb=verb, args={}, raw=line) if not body else None

    # Peel options from the right. Stop at the closing quote so even literal
    # "ttl=500" inside a subtitle survives, along with spaces and contractions.
    parsed = _parse_overlay_options(body, _OVERLAY_OPTIONS[verb])
    if parsed is None:
        return None
    body, args = parsed

    if verb in ("pen", "marker"):
        # Tolerate SVG path letters (`M 610 420 L 590 445`, `L590`), arrows (`->`), and tuple brackets
        cleaned_body = re.sub(r"->|→", " ", body)
        raw_tokens = [tok for tok in re.split(r"[\s,;，]+", cleaned_body) if tok]
        nums: list[str] = []
        for tok in raw_tokens:
            t = tok.strip("()[]")
            if not t or re.fullmatch(r"[MLQCSZHVmlqcszhv]", t):
                continue
            if re.fullmatch(r"[MLQCSmlqcs][+-]?\d+(?:\.\d+)?", t):
                t = t[1:]
            nums.append(t)
        if len(nums) < 4 or len(nums) % 2:
            return None
        args["points"] = [list(_parse_xy(x, y)) for x, y in zip(nums[::2], nums[1::2])]
    else:
        if verb == "label":
            x, y, body = re.split(r"[\s,;，]+", body, maxsplit=2)
            args["x"], args["y"] = _parse_xy(x, y)
            args.setdefault("bg", True)
        text = _unquote(body)
        if not text.strip():
            return None
        args["text"] = text
    return ActionCommand(verb=verb, args=args, raw=line)


def parse_action_line(raw_line: str) -> ActionCommand | None:
    line = _clean_line(raw_line)
    if not line or line.startswith("#") or line.startswith("```"):
        return None
    if line.startswith("{") and line.endswith("}"):
        try:
            obj = json.loads(line)
            if isinstance(obj, dict) and isinstance(obj.get("verb"), str):
                verb = obj["verb"].strip().lower()
                return ActionCommand(verb=verb, args={k: v for k, v in obj.items() if k != "verb"}, raw=line)
        except json.JSONDecodeError:
            pass

    # Handle string-argument verbs BEFORE shlex.split so contractions (It's) or unclosed quotes never drop replies!
    parts = line.split(None, 1)
    first_verb = parts[0].lower()
    overlay_verb = _OVERLAY_ALIASES.get(first_verb, first_verb)
    if overlay_verb in _OVERLAY_OPTIONS:
        try:
            return _parse_overlay(overlay_verb, parts[1] if len(parts) == 2 else "", line)
        except (ValueError, OverflowError):
            return None
    if first_verb in ("circle", "ellipse") and len(parts) == 2 and "=" in parts[1]:
        try:
            if (sampled := _sample_overlay_shape(first_verb, parts[1], line)) is not None:
                return sampled
        except (ValueError, OverflowError):
            return None
    if first_verb in _STRING_VERBS and len(parts) == 2:
        text = _unquote(parts[1])
        if text:
            if first_verb in ("say", "reply", "answer", "popup", "speak"):
                norm_verb = "say"
            elif first_verb in ("escalate", "plan"):
                norm_verb = "escalate"
            else:
                norm_verb = first_verb
            return ActionCommand(verb=norm_verb, args={"text": text}, raw=line)
        return None

    try:
        tokens = shlex.split(line)
    except ValueError:
        return None
    if not tokens:
        return None
    verb, rest = tokens[0].lower(), tokens[1:]
    try:
        if verb in ("move", "click", "double_click", "right_click") and len(rest) >= 2:
            x, y = _parse_xy(rest[0], rest[1])
            args = {"x": x, "y": y}
            if verb == "click" and len(rest) >= 3:
                args["button"] = rest[2].lower()
            return ActionCommand(verb=verb, args=args, raw=line)
        if verb == "drag" and len(rest) >= 4:
            x1, y1 = _parse_xy(rest[0], rest[1])
            x2, y2 = _parse_xy(rest[2], rest[3])
            return ActionCommand(
                verb="drag",
                args={"x1": x1, "y1": y1, "x2": x2, "y2": y2},
                raw=line,
            )
        if verb in ("stroke", "polyline", "path", "draw_path") and len(rest) >= 2:
            # Support `stroke x1 y1 x2 y2 ...` AND `stroke (x1,y1) (x2,y2) ...`
            nums: list[str] = []
            for tok in rest:
                for piece in re.split(r"[,;]+", tok):
                    p = piece.strip().strip("()[]")
                    if p:
                        nums.append(p)
            if len(nums) >= 4:
                pts: list[list[int]] = []
                for i in range(0, len(nums) - 1, 2):
                    px, py = _parse_xy(nums[i], nums[i + 1])
                    pts.append([px, py])
                if len(pts) >= 2:
                    return ActionCommand(verb="stroke", args={"points": pts}, raw=line)
        if verb == "circle" and len(rest) >= 1:
            nums = [p for tok in rest for p in re.split(r"[,;]+", tok) if p.strip().strip("()[]")]
            if len(nums) >= 3:
                cx, cy = _parse_xy(nums[0], nums[1])
                r = max(2, min(2000, int(round(float(nums[2].strip("()[]"))))))
                segs = max(12, min(72, int(round(float(nums[3].strip("()[]")))))) if len(nums) >= 4 else 36
                return ActionCommand(verb="circle", args={"cx": cx, "cy": cy, "r": r, "segments": segs}, raw=line)
        if verb == "ellipse" and len(rest) >= 1:
            nums = [p for tok in rest for p in re.split(r"[,;]+", tok) if p.strip().strip("()[]")]
            if len(nums) >= 4:
                cx, cy = _parse_xy(nums[0], nums[1])
                rx = max(2, min(2000, int(round(float(nums[2].strip("()[]"))))))
                ry = max(2, min(2000, int(round(float(nums[3].strip("()[]"))))))
                angle = float(nums[4].strip("()[]")) if len(nums) >= 5 else 0.0
                segs = max(12, min(72, int(round(float(nums[5].strip("()[]")))))) if len(nums) >= 6 else 36
                return ActionCommand(
                    verb="ellipse",
                    args={"cx": cx, "cy": cy, "rx": rx, "ry": ry, "angle": angle, "segments": segs},
                    raw=line,
                )
        if verb in ("mouse_down", "mouse_up") and len(rest) >= 2:
            x, y = _parse_xy(rest[0], rest[1])
            return ActionCommand(verb=verb, args={"x": x, "y": y}, raw=line)
        if verb == "scroll" and len(rest) >= 4:
            x, y = _parse_xy(rest[0], rest[1])
            return ActionCommand(
                verb="scroll",
                args={
                    "x": x,
                    "y": y,
                    "dx": int(round(float(rest[2].strip("(),[]")))),
                    "dy": int(round(float(rest[3].strip("(),[]")))),
                },
                raw=line,
            )
        if verb in ("press", "hotkey") and len(rest) >= 1:
            keys = [k.strip().lower() for k in rest[0].split("+") if k.strip()]
            return ActionCommand(verb=verb, args={"keys": keys}, raw=line)
        if verb == "wait" and len(rest) >= 1:
            return ActionCommand(verb="wait", args={"ms": max(0, min(10_000, int(round(float(rest[0])))))}, raw=line)
        if verb == "noop":
            return ActionCommand(verb="noop", args={}, raw=line)
        if verb in ("escalate", "plan"):
            return ActionCommand(verb="escalate", args={"text": " ".join(rest).strip() or "hand off to slow planner"}, raw=line)
    except (ValueError, TypeError):
        return None
    return None


class LineActionParser:
    def __init__(self) -> None:
        self._buf = ""

    def feed(self, chunk: str) -> list[ActionCommand]:
        self._buf += chunk
        out: list[ActionCommand] = []
        while "\n" in self._buf:
            line, self._buf = self._buf.split("\n", 1)
            if (cmd := parse_action_line(line)) is not None:
                out.append(cmd)
        return out

    def flush(self) -> list[ActionCommand]:
        if not self._buf.strip():
            self._buf = ""
            return []
        cmd = parse_action_line(self._buf)
        self._buf = ""
        return [cmd] if cmd is not None else []


_INSTANT_CLEAR_RE = re.compile(
    r"(?:请?(?:帮我)?(?:(?:清除|清空|清屏|擦掉)(?:一下)?(?:画笔|涂鸦|字幕)|擦掉画)(?:一下)?"
    r"|(?:please\s+)?clear\s+(?:the\s+)?(?:ink|drawing|overlay|captions))[\s。.!！]*",
    re.IGNORECASE,
)
_DESTRUCTIVE_PARTIAL_RE = re.compile(
    r"(?:删|清空|卸载|发送|发出|提交|付款|支付|关闭|退出|重启|关机|"
    r"\b(?:delete|remove|rm|send|submit|pay|purchase|close|quit|exit|kill|shutdown)\b)",
    re.IGNORECASE,
)
_OPEN_VERB_RE = re.compile(
    r"(?:打开|启动|切到|切换|进入|回到|进一下|开一下|\b(?:open|launch|start|go to|visit|switch to)\b)",
    re.IGNORECASE,
)
_INSTANT_SITES: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"(?:bilibili|b站|哔哩哔哩|beli\s*beli)", re.IGNORECASE), "https://www.bilibili.com"),
    (re.compile(r"\bgithub\b", re.IGNORECASE), "https://github.com"),
    (re.compile(r"\barxiv\b", re.IGNORECASE), "https://arxiv.org"),
    (re.compile(r"(?:\byoutube\b|油管)", re.IGNORECASE), "https://www.youtube.com"),
    (re.compile(r"(?:\bgoogle\b|谷歌搜索)", re.IGNORECASE), "https://www.google.com"),
    (re.compile(r"(?:百度|\bbaidu\b)", re.IGNORECASE), "https://www.baidu.com"),
)
_INSTANT_APPS: tuple[tuple[re.Pattern[str], str], ...] = (
    (re.compile(r"(?:vs\s*code|visual\s*studio\s*code)", re.IGNORECASE), "Visual Studio Code"),
    (re.compile(r"(?<![a-z])safari(?![a-z])", re.IGNORECASE), "Safari"),
    (re.compile(r"(?:谷歌浏览器|(?:打开|启动|切到|回到)\s*浏览器|(?<![a-z])chrome(?![a-z]))", re.IGNORECASE), "Google Chrome"),
    (re.compile(r"(?:终端|\bterminal\b)", re.IGNORECASE), "Terminal"),
    (re.compile(r"(?:备忘录|\bnotes\b)", re.IGNORECASE), "Notes"),
    (re.compile(r"(?:计算器|\bcalculator\b)", re.IGNORECASE), "Calculator"),
    (re.compile(r"(?:微信|\bwechat\b)", re.IGNORECASE), "WeChat"),
    (re.compile(r"(?:飞书|\blark\b|\bfeishu\b)", re.IGNORECASE), "Lark"),
    (re.compile(r"(?:无边记|画板|白板|\bfreeform\b)", re.IGNORECASE), "Freeform"),
    (re.compile(r"(?:访达|\bfinder\b)", re.IGNORECASE), "Finder"),
    (re.compile(r"(?:系统设置|\bsettings\b)", re.IGNORECASE), "System Settings"),
    (re.compile(r"(?:邮件|\bmail\b)", re.IGNORECASE), "Mail"),
    (re.compile(r"(?:日历|\bcalendar\b)", re.IGNORECASE), "Calendar"),
)


def match_instant_clear(text: str) -> ActionCommand | None:
    """Match only a standalone request to clear the overlay, never a general erase request."""
    if _INSTANT_CLEAR_RE.fullmatch(text.strip()):
        return ActionCommand(verb="clear", args={}, raw="clear")
    return None


_LAUNCH_NAMES = {
    "safari": "Safari", "safari浏览器": "Safari",
    "谷歌浏览器": "Google Chrome", "chrome": "Google Chrome",
    "chrome浏览器": "Google Chrome", "googlechrome": "Google Chrome",
    "googlechrome浏览器": "Google Chrome",
    "计算器": "Calculator", "calculator": "Calculator",
    "时钟": "Clock", "clock": "Clock",
    "词典": "Dictionary", "dictionary": "Dictionary",
    "系统设置": "System Settings", "systemsettings": "System Settings",
    "活动监视器": "Activity Monitor", "activitymonitor": "Activity Monitor",
}


_QUIT_NAMES = {
    **_LAUNCH_NAMES,
    "日历": "Calendar", "calendar": "Calendar",
    "备忘录": "Notes", "notes": "Notes",
    "提醒事项": "Reminders", "reminders": "Reminders",
    "邮件": "Mail", "mail": "Mail",
    "音乐": "Music", "music": "Music",
    "预览": "Preview", "preview": "Preview",
    "文本编辑": "TextEdit", "textedit": "TextEdit",
    "微信": "WeChat", "wechat": "WeChat",
    "vscode": "Visual Studio Code", "visualstudiocode": "Visual Studio Code",
}


def match_app_quit(text: str) -> ActionCommand | None:
    """Require a complete, named quit request. Never guess an app from a homophone."""
    goal = text.strip().rstrip("。.!！").strip().casefold()
    match = re.fullmatch(r"请?(?:帮我)?(?:关闭|退出|关掉)(.+)", "".join(goal.split()))
    if not match:
        match = re.fullmatch(r"(?:please )?(?:quit|close|exit) (?:the )?(.+)", goal)
    name = _QUIT_NAMES.get("".join(match[1].split())) if match else None
    if name:
        return ActionCommand("quit_app", {"text": name}, f'quit_app "{name}"')
    return None


def match_app_launch(text: str) -> ActionCommand | None:
    """Only a complete, unambiguous launch request, never a partial or a sequence."""
    goal = re.sub(r"\s+", "", text).rstrip("。.!！").lower()
    request = re.fullmatch(r"请?(?:帮我)?(?:打开|启动)(.+)", goal)
    # A missing vowel in the mixed-language transcription is only unambiguous
    # with the explicit Chinese browser suffix.
    if request and request[1] in {"crome浏览器", "科me浏览器"}:
        return parse_action_line('open_app "Google Chrome"')
    if request and request[1] == "sfari浏览器":
        return parse_action_line('open_app "Safari"')
    english = re.fullmatch(r"(?:please\s+)?(?:open|launch|start)\s+(?:the\s+)?(.+?)",
                           text.strip().rstrip(".!。！"), re.I)
    if english:
        name = _LAUNCH_NAMES.get(re.sub(r"\s+", "", english[1]).lower())
        return parse_action_line(f'open_app "{name}"') if name else None
    if request and (name := _LAUNCH_NAMES.get(request[1])):
        return parse_action_line(f'open_app "{name}"')
    return None


def match_direct_voice_command(text: str) -> ActionCommand | None:
    """Only standalone, final requests with no screen-dependent interpretation."""
    if quit_cmd := match_app_quit(text):
        return quit_cmd
    if launch := match_app_launch(text):
        return launch
    goal = re.sub(r"\s+", "", text).rstrip("。.!！").lower()
    en = " ".join(text.lower().strip().rstrip("。.!！").split())
    arrow = re.fullmatch(r"(?:please )?press (?:the )?(up|down|left|right)(?: arrow)?(?: key)?", en)
    if arrow:
        return parse_action_line(f"press {arrow[1]}")
    scroll = re.fullmatch(r"(?:请)?(?:向|往)(上|下)(?:滚动|翻页)(?:一页)?", goal)
    english_scroll = re.fullmatch(r"(?:please )?(?:scroll|page) (up|down)(?: one page)?", en)
    if scroll or english_scroll:
        up = scroll[1] == "上" if scroll else english_scroll[1] == "up"
        return parse_action_line("press pageup" if up else "press pagedown")
    from .browser_intent import is_page_back
    if is_page_back(text):
        return parse_action_line("hotkey cmd+[")
    if goal in {"按上见", "按上健"}:
        return parse_action_line("press UP")
    key = re.fullmatch(r"请?(?:帮我)?(?:按(?:一下|下)?(?:方向键?)?向?([上下左右])键|方向键?向([上下左右]))", goal)
    if key:
        direction = {"上": "UP", "下": "DOWN", "左": "LEFT", "右": "RIGHT"}[key[1] or key[2]]
        return parse_action_line(f"press {direction}")
    return None


def match_instant_partial_prep(partial_text: str) -> ActionCommand | None:
    """Zero-LLM overlay clear or speculative reversible app/site open mid-sentence."""
    text = (partial_text or "").strip()
    if clear := match_instant_clear(text):
        return clear
    if not text or _DESTRUCTIVE_PARTIAL_RE.search(text) or re.search(r"别|不要|不用|不想|不需要|取消|don't|do not", text, re.I):
        return None
    if not _OPEN_VERB_RE.search(text):
        return None
    if launch := match_app_launch(text):
        return launch
    # An incomplete "Open Google ..." can still become a Chrome launch.
    if re.search(r"\bgoogle\b", text, re.I):
        return None
    for pat, url in _INSTANT_SITES:
        if pat.search(text):
            return ActionCommand(verb="open_url", args={"text": url}, raw=f'open_url "{url}"')
    for pat, app in _INSTANT_APPS:
        if pat.search(text):
            return ActionCommand(verb="open_app", args={"text": app}, raw=f'open_app "{app}"')
    return None
