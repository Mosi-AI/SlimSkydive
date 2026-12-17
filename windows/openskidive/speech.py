"""Live voice intake. Acoustic onset pauses input; semantic commitment replaces a task."""
import asyncio
from array import array
from dataclasses import dataclass, field
import math
import re
import unicodedata

from .audio import Chunk, MS, PERIOD, SILENCE, Vad
from .metrics import clock
from .papers import copies_abstract, openreview_stage
from .qwen_asr import GEMINI_MODEL
from .routing import BLOCK, NEGATIVE, SEPARATOR, STOP, commands, personal_label, phrase, route
from .shortcuts import DIRECTIONS, direct, history_direction
from .switching import request as switch_request
from .apps import KNOWN_NAMES, normalize as app_name
from .search import targeted
from .tasks import describes_app
from .desktop_actions import window_intent, element_intent
from . import calculation, desktop_actions
from .tasks import SENSITIVE, TASK, destination, shortcut
from .word import command as word_command


FILLERS = {"", "um", "uh", "hmm", "ah", "oh", "ok", "okay", "嗯", "啊", "呃", "哦", "唉", "喂"}
# The full ACL → Word command takes about 15 s even with the default Windows voice.
MAX_UTTERANCE_SECONDS = 28
BOARD_HISTORY_MS = 80
EARLY_GUARD = .20
PREFIX = {"open", "click", "click on", "move to", "go to", "please", "can you", "play",
          "打开", "帮我打开", "请帮我", "帮我", "点一下", "点击", "帮我点击", "帮我玩", "移动到"}
COMMAND = re.compile(
    r"^(?:(?:open|go to|switch|launch|bring|start|click|tap|single|left|move|hover|point|scroll|"
    r"page|next|previous|play|continue|keep|help|search|find|look|show|locate|read|select|navigate|"
    r"run|press|type|close|go|visit|tell|which|what|how|where|why|repeat|pause|resume|pick|choose|"
    r"copy|save|write|append|replace|change|summari[zs]e|explain)\b|"
    r"(?:请|帮我|给我|你|找|搜|打|开|启动|切|点|选|移|指|滑|滚|上|下|往|向|翻|进|回|到|看|读|"
    r"玩|开始|继续|自动|页面|网页|屏幕|把|让|告诉|在|按|输入|用|试|再|去|显示|查看|关闭|定位|放|如何|怎么|"
    r"替我|随便|随机|将|复制|保存|总结|解释|概括|写入|拷贝))")
STOP_WORDS = STOP | {"暂停", "先停下", "别点了", "停一下吧", "stop now", "please stop", "stop it",
                     "stop playing", "stop scrolling", "stop please", "cancel that", "never mind"}

# Whole-utterance homophones only, gated again at dispatch on the same board.
BOARD_TRANSCRIPTS = {"享有": "向右", "向佑": "向右", "向佐": "向左", "相左": "向左"}

# Interim transcripts are cumulative. Only consume a complete sequence of
# direction words, never a direction embedded in a longer desktop command.
_BOARD_WORD = re.compile(r"(?:向|往)?\s*([上下左右])|(?:up|down|left|right)(?![a-z])")
_BOARD_SEPARATOR = re.compile(r"[\s,.!?。！？、;；]*")


def board_directions(text, *, partial=False):
    text = normalize(text)
    if partial:
        # A partial may already include the start of the *next* word.
        text = re.sub(r"(?:[向往]|\b(?:u|d|do|dow|l|le|lef|r|ri|rig|righ))$", "", text)
    keys = []
    pos = 0
    while pos < len(text):
        word = _BOARD_WORD.match(text, pos)
        if not word or len(keys) >= 32:
            return []
        keys.append(DIRECTIONS[word[1]] if word[1] else word[0])
        pos = _BOARD_SEPARATOR.match(text, word.end()).end()
    return keys


def normalize(text):
    return " ".join(unicodedata.normalize("NFKC", text).casefold().split()).strip(" 。,.!?，！？…")


_WEB_BREAK = re.compile(r"(" + SEPARATOR.pattern + r"|再(?=前进|后退|上滚|下滚)|[,。.;、；!?]+"
                        r"|(?<=前进|后退|滚动|滑动)\s*(?=前|后|[向往]|[上下][滚滑]))")
_WEB_TAIL = re.compile(r"然|接|再|向|往|前|后|[向往]?[上下]|go|scroll|and|and then")


def web_units(text, *, partial=False):
    """Canonical history steps and individual wheel ticks in a cumulative transcript."""
    text = normalize(text)
    if not text or len(text) > 400 or BLOCK.search(text) or NEGATIVE.search(text):
        return []
    if partial:
        # A count may arrive before its classifier, e.g. 向下滚动三 → 向下滚动三格.
        text = re.sub(r"(?<=[滚滑动])[一两二三四五六七八九十\d]+$", "", text)
    pieces = _WEB_BREAK.split(text)
    units = []
    explicit = False
    clauses = 0
    for index, piece in enumerate(pieces):
        piece = piece.strip()
        if index % 2:
            explicit |= bool(SEPARATOR.search(piece) or piece.startswith("再"))
            continue
        if not piece or (partial and index == len(pieces)-1 and _WEB_TAIL.fullmatch(piece)):
            continue
        clauses += 1
        if clauses > 5 or re.search(r"(?<!一)点|按", piece):
            return []
        goal = phrase(piece)
        if direction := history_direction(goal):
            # Repeated ASR words count once unless an explicit connector separates them.
            if units and direction == units[-1] and not explicit:
                continue
            units.append(direction)
        elif re.search(r"[上下][滚滑]|\b(?:up|down)\b", goal):
            try:
                owner, action = route(goal, None, "", ())
            except ValueError:
                return []
            if (owner != "local" or not action or action.name != "scroll"
                    or not 1 <= action.args["steps"] <= 20):
                return []
            units.extend(["scroll " + action.args["direction"]] * action.args["steps"])
        else:
            return []
        explicit = False
    return units


def classify(text):
    norm = normalize(text)
    if norm in STOP_WORDS:
        return "stop"
    if norm in FILLERS:
        return "noise"
    if norm in PREFIX or norm.endswith((" then", "然后", "接着")):
        return "prefix"
    try:
        parts = commands(text)
        if (direct(parts[0]) or word_command(parts[0]) or switch_request(parts[0])
                or calculation.parse(text) or calculation.parse(parts[0]) or desktop_actions.outcome_request(text)
                or window_intent(parts[0]) or element_intent(parts[0])
                or personal_label(parts[0]) or targeted(parts[0])):
            return "command"
    except ValueError as exc:
        return "check" if str(exc) == "voice_check" else "blocked"
    if parts == ["停止"]:
        return "stop"
    if re.match(r"^(?:abstract|摘要|粘贴|paste\b)", norm) and copies_abstract(text):
        return "command"
    return "command" if COMMAND.match(parts[0].casefold()) or TASK.match(parts[0]) else "unknown"


class Gate:
    """Estimate the noise floor on quiet frames only. Preserve low-energy word endings."""
    def __init__(self):
        self.floor = 36.
        self.hang = 0

    def apply(self, frame):
        samples = array("h", frame.pcm)
        rms = math.sqrt(sum(x*x for x in samples)/len(samples))
        threshold = max(72., self.floor*2.6)
        if rms < threshold:
            self.floor = max(16., min(360., self.floor*.96 + rms*.04))
        if rms > threshold:
            self.hang = 9
        else:
            self.hang = max(0, self.hang-1)
        return (frame if self.hang else Chunk(SILENCE, frame.end)), min(1., rms/2400), rms > threshold


@dataclass(eq=False)
class Speech:
    start: float
    last: float
    window: int
    audio: asyncio.Queue = field(default_factory=lambda: asyncio.Queue(
        maxsize=MAX_UTTERANCE_SECONDS * 1000 // MS + 20))
    endpoint: float | None = None
    sent: float | None = None
    stopped: bool = False
    queued: bool = False
    queued_at: float | None = None
    dequeued_at: float | None = None
    final_at: float | None = None
    discarded: bool = False
    mark: object = None
    on_board: bool = False
    on_web: bool = False
    quick: bool = False
    transient: bool = False
    tentative: list[str] = field(default_factory=list)
    stream_units: list[str] = field(default_factory=list)
    review_at: float | None = None
    window_title: str | None = field(default=None, repr=False)

    def follows_board(self, earlier):
        """Only extend an already recognized direction sequence in the same game."""
        return (self.quick and self.on_board and earlier is not None and earlier.quick
                and earlier.on_board and earlier.window == self.window
                and bool(earlier.stream_units) and earlier.endpoint is not None
                and earlier.start < self.start and not earlier.stopped)


class Voice:
    """One audio queue per utterance. Only accepted transcripts get a desktop turn."""
    def __init__(self, ctrl):
        self.ctrl = ctrl
        # Retain the longest onset history. Select the portion to send once
        # we know the foreground window and speech provider.
        self.vad = Vad(ctrl.args.silence_ms, ctrl.args.vad, history_ms=320)
        self.gate = Gate()
        self.pending = set()
        self.queue = asyncio.Queue(maxsize=4)
        self.active = None
        self.prefix = None
        self.reviewing = None
        self.strong = 0
        self.meter_at = 0
        self.since = float("-inf")
        self.signal = getattr(ctrl.args, "speech_event", lambda *args: None)

    def can_stream(self, speech):
        return all(p is speech or speech.follows_board(p) for p in self.pending)

    def update_hold(self):
        # Only the command sequence owning the current turn may run while
        # speech is pending. A new onset still pauses all input immediately.
        owner = self.ctrl.stream_speech
        if self.prefix or (self.pending and (owner is None or not self.can_stream(owner))):
            self.ctrl.ready.clear()
        else:
            self.ctrl.ready.set()

    def feed(self, frame):
        frame, level, strong = self.gate.apply(frame)
        if frame.end-self.meter_at >= .08:
            self.signal("level", level)
            self.meter_at = frame.end
        self.strong = self.strong+1 if strong else 0
        if not self.vad.active and not strong:
            frame = Chunk(SILENCE, frame.end)
        event = self.vad.push(frame)
        if not event:
            return
        kind, frames = event
        if kind == "start":
            speech = self.active = Speech(frames[-2].end-PERIOD, frame.end, self.ctrl.device.focus())
            if speech.window and getattr(self.ctrl.device, "is_word", lambda _: False)(speech.window):
                # WPS can switch documents without changing its window handle.
                speech.window_title = self.ctrl.device.win.title(speech.window)
            if getattr(self.ctrl.device, "on_board", None):
                speech.on_board = self.ctrl.device.on_board(speech.window)
            if (not speech.on_board and speech.window
                    and getattr(self.ctrl.device, "on_web", lambda _: False)(speech.window)):
                speech.on_web = True
                speech.window_title = self.ctrl.device.win.title(speech.window)
            speech.quick = (not self.prefix and (speech.on_board or speech.on_web)
                            and self.ctrl.args.transcribe_model == GEMINI_MODEL)
            history = (BOARD_HISTORY_MS if speech.quick else 320) if speech.on_board else 200
            frames = frames[-(history // MS):]
            self.pending.add(speech)
            self.update_hold()
            self.ctrl._abort("prepare")
            self.signal("phase", "Hearing")
            self.energy_frames = min(self.strong, 2)
        else:
            speech = self.active
            if speech is None:
                return
            self.energy_frames += int(strong)
            if kind == "voice":
                speech.last = frame.end
        if speech.discarded:
            if kind == "end":
                self.active = None
            return
        if speech.audio.full() or frame.end-speech.start > MAX_UTTERANCE_SECONDS:
            self.reject(speech, "speech_too_long")
            return
        speech.audio.put_nowait((kind, frames))
        # Start transport one frame sooner. A two-frame noise burst still
        # cannot issue any input, even if the recognizer guesses a direction.
        speech.transient = self.energy_frames < 3
        early = speech.quick and speech.on_board and self.energy_frames >= 2
        if (not speech.transient or early) and not speech.queued:
            self.cancel_review()
            if self.queue.full():
                self.reject(speech, "audio_backlog")
                return
            speech.queued = True
            speech.queued_at = clock()
            self.queue.put_nowait(speech)
        if kind == "end":
            speech.endpoint = clock()
            self.active = None
            if not speech.queued:
                self.complete(speech, "noise")
                return
            if self.ctrl.timeline:
                speech.mark = self.ctrl.timeline.resolve(speech.window, speech.start, speech.last, self.since)
            self.since = speech.endpoint
            self.signal("phase", "Transcribing")

    def complete(self, speech, status):
        speech.discarded = True
        self.pending.discard(speech)
        self.update_hold()
        now = clock()
        row = dict(status=status, voice_ms=round((speech.last-speech.start)*1000),
                   final_ms=round(((speech.review_at or now)-speech.endpoint)*1000) if speech.endpoint else None)
        if speech.queued_at is not None and speech.dequeued_at is not None:
            row["asr_queue_ms"] = round((speech.dequeued_at-speech.queued_at)*1000)
        if speech.sent is not None and speech.final_at is not None:
            row["asr_end_to_final_ms"] = round((speech.final_at-speech.sent)*1000)
        if speech.review_at:
            row["interpret_ms"] = round((now-speech.review_at)*1000)
        self.ctrl.log.write("speech", row)
        if not self.pending and not self.prefix and status != "accepted":
            self.signal("phase", "Listening" if self.ctrl.done.is_set() or not self.ctrl.current else "Working")

    def drop_prefix(self):
        if self.prefix:
            self.prefix[2].cancel()
            self.prefix = None
        self.update_hold()

    def reject(self, speech, reason):
        self.cancel_review()
        self.drop_prefix()
        self.ctrl.cancel(reason)
        self.complete(speech, reason)
        self.signal("issue", reason)

    def partial(self, speech, text):
        if speech not in self.pending or speech.stopped or speech.transient:
            return
        self.signal("partial", text)
        if normalize(text) in STOP_WORDS:
            speech.stopped = True
            self.cancel_review()
            self.drop_prefix()
            self.ctrl.cancel("stopped")
            self.signal("issue", "stopped")
        elif (speech.on_board or speech.on_web) and not self.prefix and self.can_stream(speech):
            parse = board_directions if speech.on_board else web_units
            units = parse(text, partial=True)
            if speech.quick:
                previous, speech.tentative = speech.tentative, units
                committed = speech.stream_units
                # The browser grammar already requires a scroll verb. Bare
                # English history guesses sometimes precede a Chinese command.
                guard = speech.on_board or normalize(text) in ("back", "forward")
                if (guard and clock()-speech.last < EARLY_GUARD and len(units) > len(committed)
                        and units[:len(committed)] == committed):
                    # Ignore a lone early guess. During continuous speech a
                    # growing transcript can confirm the preceding command.
                    if len(previous) > len(committed) and units[:len(previous)] == previous:
                        units = previous
                    elif speech.on_board and len(units) > len(committed)+1:
                        units = units[:-1]
                    else:
                        return
            if units:
                self.ctrl.stream_update(speech, units, final=False)
            elif speech.stream_units and self.ctrl.stream_speech is speech:
                self.ctrl.cancel("board_revision" if speech.on_board else "web_revision")

    def wait_for_clause(self, speech, text, stage):
        """One short, cancellable window for a split OpenReview dictation."""
        loop = asyncio.get_running_loop()

        def expire():
            if self.pending:
                self.prefix = (speech, text, loop.call_later(.15, expire))
                return
            self.pending.add(speech)
            self.drop_prefix()
            if not self.ctrl.accepting or self.ctrl.device.quit():
                self.reject(speech, "interrupted")
            elif stage == "analysis":
                self.reject(speech, "incomplete")
            else:
                # Re-enter the normal focus, transcript age and intent checks.
                self.final(speech, text, settled=True)

        delay = .65 if stage == "site" else 1.25
        self.pending.discard(speech)
        self.prefix = (speech, text, loop.call_later(delay, expire))
        self.update_hold()
        self.signal("phase", "Listening for the next step")

    def final(self, speech, text, *, settled=False):
        if speech not in self.pending:
            return
        if speech.transient:
            self.complete(speech, "noise")
            return
        if self.reviewing and self.reviewing[0] is speech:
            return
        self.cancel_review()
        ctrl = self.ctrl
        status = classify(text)
        if speech.stopped or status == "stop":
            self.drop_prefix()
            ctrl.cancel("stopped")
            self.signal("heard", text)
            if not speech.stopped:
                self.signal("issue", "stopped")
            self.complete(speech, "stopped")
            return
        if speech.stream_units:
            # Even an interrupted or failed early turn owns this ASR segment.
            # Never hand its final transcript back to the ordinary command path.
            self.signal("heard", text)
            if ctrl.stream_speech is speech:
                if self.can_stream(speech):
                    parse = board_directions if speech.on_board else web_units
                    ctrl.stream_update(speech, parse(text), final=True)
                elif all(p is speech or p.follows_board(speech) for p in self.pending):
                    # Preserve accepted keys, never append a late tail behind
                    # a new utterance. A correction still stops unsent keys.
                    keys = board_directions(text)
                    ctrl.stream_update(speech, keys[:len(speech.stream_units)], final=True)
                else:
                    ctrl.cancel("superseded")
            self.complete(speech, "accepted")
            return
        if status == "noise":
            self.complete(speech, "noise")
            return
        if self.prefix:
            first, previous, _ = self.prefix
            self.drop_prefix()
            if first.window == speech.window and speech.start-first.endpoint < 1.65:
                joined = previous.strip(" 。,，.!?") + " " + text
                if not openreview_stage(previous) or openreview_stage(joined):
                    text = joined
                    status = classify(text)
        if not settled:
            self.signal("heard", text)
        correction = BOARD_TRANSCRIPTS.get(normalize(text))
        if correction and speech.on_board:
            if not ctrl.device.on_board(speech.window):
                self.reject(speech, "target_changed")
                return
            text = correction
            status = "command"
            self.signal("action", "2048  ·  Interpreted as " + correction)
        if status == "prefix":
            def expire():
                if self.pending and self.prefix:
                    self.prefix = (speech, text, asyncio.get_running_loop().call_later(.25, expire))
                    return
                self.drop_prefix()
                ctrl.cancel("incomplete")
                self.signal("issue", "incomplete")
            self.prefix = (speech, text, asyncio.get_running_loop().call_later(1.65, expire))
            self.complete(speech, "prefix")
            return
        if status == "check":
            self.complete(speech, status)
            self.signal("issue", "voice_check")
            return
        if status not in ("unknown", "command") or (status == "unknown" and SENSITIVE.search(text)):
            self.reject(speech, "ambiguous_or_blocked")
            return
        if not speech.endpoint or not speech.sent or clock()-speech.endpoint > ctrl.args.timeout:
            self.reject(speech, "asr_timeout")
            return
        if not speech.window or ctrl.device.focus() != speech.window:
            self.reject(speech, "lost_focus")
            return
        if not settled and status == "command":
            stage = openreview_stage(text)
            if stage and stage != "saved":
                self.wait_for_clause(speech, text, stage)
                return
        if (speech.on_board or speech.on_web) and self.can_stream(speech):
            # A short burst can finish before the first interim arrives.
            units = board_directions(text) if speech.on_board else web_units(text)
            if units and (speech.quick or len(units) > 1):
                ctrl.stream_update(speech, units, final=True)
                self.complete(speech, "accepted")
                return
        if calculation.parse(text) or (desktop_actions.outcome_request(text)
                and hasattr(ctrl.device, "is_web_window") and not ctrl.device.is_web_window(speech.window)):
            self.accept(speech, text)
            return
        # A plain destination and an indirect request for the same destination
        # should reach the same resolver. Keep exact app/URL shortcuts local.
        word_request = word_command(text) and getattr(ctrl.device, "is_word", lambda _: False)(speech.window)
        target = "" if word_request or personal_label(text) or targeted(text) else destination(text)
        if target:
            key = app_name(target)
            try:
                reserved = direct(normalize(text)) or direct("打开" + key)
                catalog = getattr(getattr(ctrl.device, "apps", None), "catalog", None)
                known = (key in KNOWN_NAMES or (catalog and catalog.contains(key))
                         or (not reserved and shortcut("打开" + target)))
            except ValueError as exc:
                self.reject(speech, str(exc))
                return
            if known and not reserved:
                self.accept(speech, "打开" + target, original=text)
                return
            if not reserved and describes_app(target):
                self.accept(speech, "任务模式 " + text, original=text)
                return
            if not reserved and re.fullmatch(r"[\w -]+", target):
                status = "unknown"
        if status == "unknown":
            # Keep the existing turn paused, not cancelled, until there is an actual command.
            if any(other.start > speech.start for other in self.pending):
                self.complete(speech, "superseded")
                return
            self.signal("phase", "Checking intent")
            speech.review_at = clock()
            job = asyncio.create_task(self.review(speech, text, ctrl.generation))
            self.reviewing = speech, job
            ctrl.jobs.add(job)
            job.add_done_callback(ctrl.jobs.discard)
            return
        self.accept(speech, text)

    def cancel_review(self):
        if self.reviewing:
            speech, job = self.reviewing
            self.reviewing = None
            job.cancel()
            self.complete(speech, "superseded")

    async def review(self, speech, text, generation):
        ctrl = self.ctrl
        error = "not_command"
        try:
            async with asyncio.timeout(ctrl.args.timeout):
                command = await ctrl.interpret(speech, text)
        except asyncio.CancelledError:
            raise
        except Exception as exc:
            # Only known validation codes are safe to log. SDK messages can contain speech or keys.
            reason = str(exc) if isinstance(exc, ValueError) and str(exc) in (
                "invalid_proposal", "invalid_intent", "invalid_arguments", "action_mismatch",
                "wrong_request", "unexpected_proposal", "cancelled_proposal", "session_expired",
                "relay_error", "partial_response", "invalid_site") else "provider_failure"
            ctrl.log.write("provider_error", dict(stage="interpret", error=type(exc).__name__, reason=reason))
            command, error = None, "model_error"
        if not self.reviewing or self.reviewing[0] is not speech:
            return
        self.reviewing = None
        if (not ctrl.accepting or generation != ctrl.generation or speech.stopped
                or speech not in self.pending or ctrl.device.quit()):
            self.complete(speech, "superseded")
        elif ctrl.device.focus() != speech.window:
            self.reject(speech, "lost_focus")
        elif not command:
            self.complete(speech, error)
            self.signal("issue", error)
        else:
            self.accept(speech, command, original=text)

    def accept(self, speech, text, *, original=None):
        ctrl = self.ctrl
        if ctrl.repeats_history(speech, text):
            self.complete(speech, "repeat")
            return
        t = ctrl.start(speech.start, speech.last)
        ctrl.spoken = original or text
        if original:
            ctrl.task_until = speech.endpoint + 90
        t.board_only = speech.on_board
        t.window, t.endpoint, t.sent = speech.window, speech.endpoint, speech.sent
        t.voice_window_title = speech.window_title
        if speech.mark is not None:
            ctrl.candidate = speech.mark
        self.complete(speech, "accepted")
        self.signal("phase", "Working")
        ctrl.transcript(t.token, text, final=True)
