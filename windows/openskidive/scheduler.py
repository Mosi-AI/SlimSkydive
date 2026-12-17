"""Single writer for the opt-in desktop scheduler. Ingress and state transitions
run on the audio event loop. Workers only return proposals tagged at creation.
"""
import asyncio
from dataclasses import dataclass, replace
from itertools import count, groupby

from . import switching, tasks, word, desktop_actions, calculation
from .control import Action, Controller, NamedControl, Shutdown
from .metrics import clock
from .speech import Voice
from .tool_registry import WEB, DESKTOP_LOOKUPS, DESKTOP_TOOLS, check_proposal
from .session import AgentSession, Environment
from .shortcuts import KEY_NAMES, direct, resolve_document
from .pointing import changed, overview
from .routing import (PLAY, SEARCH, AmbiguousTarget, Proposal, browser_label, commands,
                      personal_label, pointer_intent, native_request, route, same_patch, targets)


READY = ("verified", "app_ready", "document_ready", "app_already_active", "page_ready")


def captured_after(frame, stamp):
    # A grab straddling a click may still contain the old page.
    return (getattr(frame, "started_at", None) or frame.at) > stamp


@dataclass(frozen=True)
class Request:
    serial: int
    generation: int
    scene: int
    turn: str
    intent: int
    frame: object
    goal: str = ""
    history: tuple = ()
    pointer: str = ""
    viewport: tuple | None = None
    avoid: tuple = ()
    general: bool = False
    apps: tuple = ()
    sites: tuple = ()
    candidates: tuple = ()
    fallback: str = ""
    utterance: str = ""
    choices: tuple[switching.Choice, ...] = ()
    app_choices: tuple[str, ...] = ()
    environment: dict | None = None
    desktop: desktop_actions.Snapshot | None = None
    native_available: bool = False
    previous_desktop: dict | None = None


@dataclass(frozen=True)
class Event:
    kind: str
    ticket: Request | str
    value: object


class Scheduler(Controller):
    """Only synchronous methods on this object may change ownership and scene."""

    def __init__(self, args, screen, device, log, brain):
        super().__init__(args, screen, device, log)
        self.brain = brain
        self.document = getattr(args, "document", None)
        self.active_task = None
        self.emit = getattr(args, "speech_event", lambda *args: None)
        self.phase = "idle"
        self.generation = self.scene = 0
        self.serials = count(1)
        self.events = asyncio.PriorityQueue(maxsize=128)
        self.latest = self.baseline = None
        self.changed_at = self.next_prepare = 0
        self.cache = self.background = self.pending = self.committed = None
        self.workers = {}
        self.jobs = set()
        self.session = AgentSession()
        self.history = self.session.history
        self.intent = 0
        self.owner = None
        self.parts = []
        self.final = None
        self.last_action = None
        self.waiting_frame = None
        self.task_until = None
        self.more = False
        self.action_label = ""
        self.avoid = set()
        self.repeated = 0
        self.refreshes = 0
        self.tried = set()
        self.active_goal = None
        self.spoken = ""
        self.input_at = 0
        self.stream_speech = None
        self.stream_times = []
        self.voice = Voice(self) if (args.command == "run" and getattr(args, "scheduler", False)
                                     and not args.early_move) else None

    def feed(self, frame):
        if self.voice is not None:
            return self.voice.feed(frame)
        super().feed(frame)

    def deadline(self, turn):
        if self.stream_speech is not None and self.stream_times and turn is self.current:
            return self.stream_times[self.intent-1] + self.args.timeout
        return self.task_until or super().deadline(turn)

    def post(self, event):
        # VAD and Esc bypass the queue entirely. Foreground results outrank prepares.
        if not self.accepting:
            return
        if self.events.full():
            self.cancel("scheduler_backlog")
            raise RuntimeError("Scheduler backlog. Stopped.")
        priority = {"executed": 0, "final": 1, "interim": 2, "model": 3, "prepare": 4}
        self.events.put_nowait((priority[event.kind], next(self.serials), event))

    def transcript(self, token, text, *, final=False):
        self.post(Event("final" if final else "interim", token, text))

    def _web_target(self, speech):
        return (speech.on_web and self.device.on_web(speech.window)
                and self.device.win.title(speech.window) == speech.window_title)

    def stream_update(self, speech, units, *, final):
        """Append only the new suffix. Keep one serial turn across ASR revisions."""
        if not self.accepting or (speech.stream_units and self.stream_speech is not speech):
            return
        if (not speech.window or self.device.quit() or self.device.focus() != speech.window
                or (speech.on_board and not self.device.on_board(speech.window))
                or (not speech.on_board and not speech.stream_units and not self._web_target(speech))):
            self.cancel("target_changed")
            speech.stopped = True
            return
        now = clock()
        if not speech.stream_units:
            if speech.follows_board(self.stream_speech):
                # Keep the existing serial writer and outstanding key receipt.
                # Only the newest utterance may append to the direction queue.
                t = self.current
                self.final = None
            else:
                t = self.start(speech.start, speech.last)
                t.board_only = t.streaming_board = speech.on_board
            self.stream_speech = speech
            self.voice.update_hold()
            # The last VAD frame is a snapshot, not an acoustic word boundary.
            self.log.write("stream_match", dict(turn=t.token, scope="board" if speech.on_board else "web",
                           final=final, before_endpoint=speech.endpoint is None,
                           onset_to_match_ms=round((now-speech.start)*1000, 2),
                           last_voice_to_match_ms=round((now-speech.last)*1000, 2)))
        else:
            t = self.current
        n = len(speech.stream_units)
        if units[:n] != speech.stream_units:
            self.cancel("board_revision" if speech.on_board else "web_revision")
            return
        if speech.on_board and len(self.parts)-self.intent + len(units)-n > 32:
            speech.stopped = True
            self.cancel("scheduler_backlog")
            return
        speech.stream_units = units
        for unit, run in groupby(units[n:]):
            size = len(list(run))
            if unit.startswith("scroll "):
                # Keep the executor's limit and normal pacing for counted scrolls.
                for start in range(0, size, 20):
                    self.parts.append(f"{unit} {min(20, size-start)} steps")
            else:
                self.parts.extend([unit] * size)
        self.stream_times.extend([now] * (len(self.parts) - len(self.stream_times)))
        if final:
            self.final = " ".join(self.parts)
        if self.phase not in ("listening", "board_wait", "web_wait"):
            return  # The execution receipt will advance to the next step.
        if self.intent < len(self.parts):
            self._next()
        elif final:
            self.finish(t, t.status)

    def repeats_history(self, speech, text):
        """A rephrasing of a paused, unsent step can release its existing ticket."""
        req, turn = self.committed, self.current
        if (not req or not turn or self.done.is_set() or self.owner != "local"
                or self.last_action != "browser_history" or len(self.parts) != 1
                or turn.steps or turn.dispatch is not None or turn.window != speech.window
                or req.scene != self.scene or req.generation != self.generation):
            return False
        try:
            parts = commands(text)
            return len(parts) == 1 and direct(parts[0]) == direct(req.goal)
        except ValueError:
            return False

    async def interpret(self, speech, text):
        """A speech review has no execution ticket and cannot submit a desktop action."""
        self.observe(self.screen.read())
        frame = self.latest
        if (not captured_after(frame, self.input_at) or frame.window != speech.window
                or self.device.focus() != speech.window
                or not self.device.safe_video(frame)):
            return None
        serial = next(self.serials)
        req = Request(serial, self.generation, self.scene, f"speech-{serial}", 0, frame,
                      goal=text, fallback="unknown")
        self.log.write("fallback", dict(request=serial, reason="unknown"))
        result = await self.brain.decide(req, None)
        if not isinstance(result, Proposal):
            raise ValueError("invalid_proposal")
        return tasks.interpreted(text, result)

    def submit(self, call_id, name, raw):
        # A legacy tool callback has no request/scene binding.
        return "missing_scheduler_ticket"

    def _abort(self, kind):
        if job := self.workers.get(kind):
            job.cancel()
        if kind == "prepare":
            self.background = None
        else:
            self.pending = None

    def _prepare(self, turn, stamp):
        # No continuous Gemini video stream in this mode. Encode a snapshot on demand.
        pass

    def start(self, start_at, last):
        turn = super().start(start_at, last)
        if getattr(self.device, "feedback", None):
            self.device.feedback(None)
        self._abort("prepare")
        self.generation += 1
        self.phase = "listening"
        self.intent = 0
        self.parts = []
        self.final = self.owner = self.committed = self.waiting_frame = None
        self.task_until = None
        self.last_action = None
        self.more = False
        self.action_label = ""
        self.avoid.clear()
        self.repeated = 0
        self.refreshes = 0
        self.tried.clear()
        self.active_goal = None
        self.spoken = ""
        return turn

    def finish(self, turn, status):
        if turn is not self.current or self.done.is_set():
            return
        self._abort("model")
        if self.active_task:
            self.active_task.cancel()
        self.phase = "interrupted" if turn.interrupted else "idle"
        if turn.interrupted:
            self.generation += 1
        if self.committed:
            # An interrupted OS call may have reached the device. Never retry it blindly.
            self._record("interrupted_after_dispatch" if turn.steps > self.steps_before else status)
        self.committed = None
        if not self.commands.empty():
            self.commands.get_nowait()
        self.parts.clear()
        self.final = None
        if self.stream_speech is not None:
            self.stream_speech = None
            self.stream_times.clear()
            self.voice.update_hold()
        super().finish(turn, status)

    def _record(self, status):
        req = self.committed
        if req.desktop:
            self.session.record_desktop(req.turn, self.action_label, status)
        if self.last_action in ("switch_window", "switch_tab", "browser_history", "click", "open_application", "calculate"):
            self.session.page = None
        if (self.stream_speech is not None and self.stream_speech.on_web
                and self.current.step_dispatch and self.current.step_dispatch >= self.decision_at):
            received = self.stream_times[req.intent-1]
            self.log.write("web_step", dict(turn=req.turn, index=req.intent, action=self.last_action,
                           transcript_to_dispatch_ms=round((self.current.step_dispatch-received)*1000, 2)))
        # Desktop tasks (tabs, history, applications) bypass before_verify.
        if (self.device.enabled and self.current.steps > self.steps_before
                and self.input_at <= self.decision_at):
            self._after_input()
        # Only in memory. Give the next decision the real outcome, including
        # actions fulfilled locally that the model never proposed.
        goal = "[text input]" if self.last_action in ("type_text", "set_value", "calculate") else req.goal
        self.history.append((req.turn, req.intent, req.scene, goal, self.action_label, status))
        self.log.write("decision", dict(turn=req.turn, intent=req.intent, scene=req.scene,
                                        generation=req.generation, owner=self.owner,
                                        request=req.serial, action=self.last_action, status=status,
                                        decision_ms=self.decision_ms,
                                        **({"operation": self.action_label.split()[-1],
                                            "backend": "win32" if req.desktop.intent.window else "uia"}
                                           if req.desktop else {}),
                                        **(self.click_info if self.last_action == "click" else {}),
                                        decision_to_result_ms=round((clock()-self.decision_at)*1000, 3)))

    def observe(self, frame):
        """Keep only the latest full frame. Compare against a stable baseline, not
        the previous frame, so gradual changes count and blinks usually do not.
        """
        if self.latest is not None and frame.at <= self.latest.at:
            return
        thumb = overview(frame.pixels)
        new = (self.latest is None or self.latest.window != frame.window or
               self.latest.pixels.size != frame.pixels.size or
               changed(self.baseline, thumb, 32, thumb.width * thumb.height * .03))
        self.latest = frame
        if new:
            self.baseline = thumb
            self.scene += 1
            self.changed_at = clock()
            self.cache = None
            self._abort("prepare")
            if self.pending:
                req = self.pending
                if (self.refreshes < 2 and self.intent < 15 and frame.window == req.frame.window and
                        not req.fallback and not req.choices and not req.app_choices and not req.desktop and
                        (req.general or PLAY.fullmatch(req.goal) or SEARCH.fullmatch(req.goal))):
                    self._abort("model")
                    self.refreshes += 1
                    self.phase = "verifying"
                    self.waiting_frame = clock() + .2
                    self.parts.insert(self.intent, req.goal)
                else:
                    self.finish(self.current, "stale_scene")

    def _snapshot(self, goal="", *, general=False):
        t = self.current if goal else None
        pointer = ""
        if t and self.mark:
            pointer = self.mark.describe(t, False)
        viewport = None
        if t and not general and PLAY.fullmatch(goal):
            viewport = self.device.game_region(t.window)
        apps = sites = candidates = ()
        if general:
            catalog = getattr(getattr(self.device, "apps", None), "catalog", None)
            apps, sites = tasks.options(goal, catalog)
            if self.args.allow_click and self.cache and self.cache[0].scene == self.scene:
                # The model selects a stable candidate by index, never by a fuzzy match.
                base, points = self.cache
                candidates = tuple(p for p in points if same_patch(base.frame, self.latest, vars(p)))
        return Request(next(self.serials), self.generation, self.scene, t.token if t else "",
                       self.intent if t else 0, self.latest, goal,
                       tuple(self.history) if t else (), pointer, viewport, tuple(sorted(self.avoid)),
                       general, apps, sites, candidates, utterance=(self.spoken or self.final or goal) if t else "",
                       previous_desktop=self.session.last_desktop if t else None)

    def _fallback(self, previous, reason, candidates=()):
        """Only for failures before input, or a read-only check after an input."""
        t = self.current
        self.observe(self.screen.read())
        if self.device.focus() != t.window or self.latest.window != t.window:
            self.finish(t, "lost_focus")
            return
        if not self.device.safe_video(self.latest):
            self.finish(t, "unsafe_frame")
            return
        checking = reason == "verify_only"
        if checking and not captured_after(self.latest, max(previous.frame.at, self.input_at)):
            self.finish(t, "unverified_step")
            return
        general = reason in ("app_not_indexed", "tab_missing")
        if general:
            self.active_goal = previous.goal
        self.owner = "model"
        self.phase = "verifying" if checking else "deciding"
        self.task_until = self.task_until or (t.endpoint or clock()) + 90
        self.pending = replace(self._snapshot(previous.goal, general=general), fallback=reason)
        if candidates:
            if any(not same_patch(previous.frame, self.latest, vars(p)) for p in candidates):
                self.finish(t, "target_changed")
                return
            self.pending = replace(self.pending, candidates=candidates)
        self.log.write("fallback", dict(turn=t.token, request=self.pending.serial, reason=reason))
        self.emit("action", "Checking the result" if checking else "Checking the screen")
        self._launch("model", self.pending)

    def _lookup(self, req, spec):
        self.phase = "deciding"
        self.emit("action", "Finding open tabs and windows")
        self.pending = replace(req, serial=next(self.serials), fallback="switch_lookup", candidates=())
        self._launch("model", self.pending, lookup=spec)

    def _found(self, req, choices):
        if isinstance(choices, str):
            self.finish(self.current, choices)
            return
        try:
            self._check(req)
        except ValueError as exc:
            self.finish(self.current, str(exc))
            return
        bound = replace(req, serial=next(self.serials), fallback="", choices=choices)
        if len(choices) == 1 and self.owner == "local":
            self._admit(bound, Proposal(choices[0].action, {"index": 0}))
        elif len(choices) > 1 and len({(c.action, c.label) for c in choices}) == 1:
            self.finish(self.current, "ambiguous_switch")
        else:
            self.owner = "model"
            self.pending = bound
            self.emit("action", "Checking matching titles")
            self._launch("model", bound)

    async def _environment(self, window):
        observe = getattr(self.device, "environment", None)
        if observe:
            try:
                async with asyncio.timeout(.7):
                    return await asyncio.to_thread(observe, window)
            except TimeoutError:
                raise ValueError("search_context_lost") from None
        return Environment(window)

    def _native_lookup(self, req, intent):
        if not intent.window and not self.args.allow_click and intent.operation != "set_value":
            raise ValueError("click_disabled")
        self.phase = "deciding"
        self.emit("action", "Checking open windows" if intent.window else "Checking native controls")
        self.pending = replace(req, serial=next(self.serials), fallback="desktop_lookup", candidates=())
        self._launch("model", self.pending, native=intent)

    def _native_found(self, req, result):
        try:
            self._check(req)
            if not isinstance(result, desktop_actions.Snapshot):
                raise ValueError(result if isinstance(result, str) else "desktop_unavailable")
            if result.source != req.frame.window or result.serial != req.serial:
                raise ValueError("target_changed")
            bound = replace(req, desktop=result, fallback="", serial=next(self.serials))
            choice = result.local()
            if choice:
                self.owner = "local"
                self._admit(bound, Proposal(*choice))
                return
            self.owner = "model"
            self.pending = bound
            self.emit("action", "Choosing a verified desktop target")
            self._launch("model", bound)
        except ValueError as exc:
            self.finish(self.current, str(exc))

    def _launch(self, kind, req, label=None, *, lookup=None, native=None):
        async def predict():
            try:
                async with asyncio.timeout(self.args.timeout):
                    if kind == "prepare":
                        value = targets(await self.brain.prepare(req))
                    elif native:
                        try:
                            value = await asyncio.to_thread(self.device.desktop_snapshot,
                                                            req.frame.window, req.serial, native)
                        except ValueError as exc:
                            value = str(exc) if str(exc).isidentifier() else "desktop_unavailable"
                    elif lookup:
                        try:
                            value = await asyncio.to_thread(switching.find, self.device, req.frame.window, **lookup)
                        except ValueError as exc:
                            value = str(exc) if str(exc) in (
                                "switch_missing", "tab_unavailable", "lost_focus", "ambiguous_switch",
                                "invalid_arguments") else "window_unavailable"
                    elif label:
                        try:
                            value = await asyncio.to_thread(
                                self.device.locate_label, req.frame.window, label,
                                navigation=bool(personal_label(req.goal)))
                        except ValueError as exc:
                            value = str(exc) if str(exc) in (
                                "ambiguous_target", "label_not_found", "lost_focus",
                                "target_changed") else "label_unavailable"
                    else:
                        observation = req
                        if req.general and not req.choices and not req.app_choices and not req.desktop:
                            try:
                                state = await self._environment(req.frame.window)
                            except ValueError:
                                state = None
                            if state and getattr(self.device, "environment", None):
                                observation = replace(req, environment=state.summary(),
                                      native_available=bool(not state.browser and self.args.allow_click
                                                            and hasattr(self.device, "desktop_snapshot")))
                        value = await self.brain.decide(observation, mark)
            except asyncio.CancelledError:
                raise
            except Exception as exc:
                # Exceptions from providers can contain prompts or endpoint credentials.
                self.log.write("provider_error", dict(stage=kind, error=type(exc).__name__))
                value = "window_unavailable" if lookup else "label_unavailable" if label else None
            self.post(Event(kind, req, value))

        mark = self.mark if kind == "model" else None
        job = asyncio.create_task(predict())
        self.jobs.add(job)
        self.workers[kind] = job

        def cleanup(task):
            self.jobs.discard(task)
            if self.workers.get(kind) is task:
                self.workers.pop(kind)
            if not task.cancelled() and task.exception() is not None:
                self.cancel("worker_failed")
        job.add_done_callback(cleanup)

    def tick(self):
        frame = self.screen.read()
        self.observe(frame)
        t = self.current
        now = clock()
        if not self.accepting:
            return
        if not t or self.done.is_set():
            if (self.ready.is_set() and self.args.precompute and not self.cache and not self.background and
                    "prepare" not in self.workers and frame.window and
                    captured_after(frame, self.input_at) and
                    frame.window == self.device.focus() and self.device.safe_video(frame)
                    and now >= max(self.changed_at + .30, self.next_prepare)):
                self.next_prepare = now + 1
                self.background = self._snapshot()
                self._launch("prepare", self.background)
            return
        if self.phase not in ("executing", "verifying") and self.device.focus() != t.window:
            self.cancel("lost_focus")
        elif t.endpoint and now > self.deadline(t):
            self.cancel("task_limit" if self.task_until else "scheduler_timeout")
        elif self.phase == "listening" and t.sent and self.final is not None:
            self._resolve(self.final)
        elif (self.ready.is_set() and self.waiting_frame is not None
              and captured_after(frame, max(self.waiting_frame, self.input_at))):
            self.waiting_frame = None
            self._next()

    def handle(self, event):
        if not self.accepting:
            return
        key, value = event.ticket, event.value
        if event.kind == "prepare":
            if key is self.background:
                self.background = None
                if (key.scene == self.scene and key.generation == self.generation
                        and captured_after(key.frame, self.input_at)
                        and value is not None and (not self.current or self.done.is_set())):
                    self.cache = key, value
                elif value is None:
                    self.next_prepare = clock() + 10
            return
        t = self.current
        if not t or self.done.is_set():
            return
        if event.kind in ("final", "interim"):
            if key != t.token or self.phase != "listening" or self.final is not None:
                return
            if event.kind == "final":
                self.final = value
                if t.sent:
                    self._resolve(value)
            elif self.args.early_move:
                self._resolve(value, partial=True)
            return
        if event.kind == "model" and key is not None and self.pending is key:
            self.pending = None
            if key.fallback == "desktop_lookup":
                self._native_found(key, value)
            elif key.fallback == "switch_lookup":
                self._found(key, value)
            elif key.fallback == "verify_only":
                # This lane can report the outcome only, even if a model proposes a retry.
                try:
                    self._check(key)
                except ValueError as exc:
                    self.finish(t, str(exc))
                else:
                    self.finish(t, "goal_reached" if value == Proposal("done", {}) else "unverified_step")
            elif value is None:
                self.finish(t, "model_error")
            elif self.owner == "browser":
                # Never replace a failed native lookup with a guessed screen coordinate.
                if isinstance(value, NamedControl):
                    self._admit(key, Proposal("click", {"x": value.x, "y": value.y}), control=value)
                else:
                    self.finish(t, value if isinstance(value, str) else "label_unavailable")
            else:
                self._admit(key, value)
        elif event.kind == "executed" and self.committed is key:
            status, verified_window = value
            self._record(status)
            self.committed = None
            self.cache = None
            self.next_prepare = clock() + .30
            if (self.owner == "local" and self.last_action != "calculate" and not key.choices and t.steps == self.steps_before
                    and status in ("app_not_indexed", "tab_missing")):
                self._fallback(key, status)
                return
            if (self.last_action == "invoke_element" and key.general and status == "dispatched"
                    and t.steps > self.steps_before and self.device.enabled):
                # An Invoke has no completion receipt. Re-observe before any further choice.
                if t.window != verified_window or self.intent >= 15:
                    self.finish(t, "unverified_step")
                    return
                self.phase = "verifying"
                self.waiting_frame = clock() + .10
                self.parts.insert(self.intent, key.goal)
                return
            if (self.last_action == "click" and status in ("dispatched", "unverified_step")
                    and self.device.enabled and t.steps > self.steps_before):
                if self.intent == len(self.parts):
                    self._fallback(key, "verify_only")
                else:
                    self.finish(t, "unverified_step")
                return
            if status == "board_stalled" and self.last_action == "arrow":
                self.avoid.add(self.action_label.split()[-1])
                if len(self.avoid) < 4 and self.intent < 15:
                    self.phase = "verifying"
                    self.waiting_frame = clock()
                    self.parts.insert(self.intent, key.goal)
                    return
            elif status == "board_stalled" and self.last_action == "press_key":
                status = "direction_unchanged"
                if self.stream_speech is None and self.intent < len(self.parts):
                    next_key = direct(self.parts[self.intent])
                    if (next_key and next_key[0] == "press_key" and
                            next_key[1]["key"] in ("left", "right", "up", "down")):
                        self.phase = "verifying"
                        self.waiting_frame = clock()
                        return
            elif status in READY:
                if key.choices or key.desktop or self.last_action == "calculate":
                    t.window = verified_window
                self.avoid.clear()
                self.repeated = 0
                self.refreshes = 0
            if self.stream_speech is not None and status in ("verified", "page_ready", "direction_unchanged", "preview"):
                speech = self.stream_speech
                if (self.last_action == "browser_history" and status in READY
                        and speech.window_title is not None):
                    speech.window_title = self.device.win.title(speech.window)
                if self.intent < len(self.parts):
                    self._next()
                elif self.final is None:
                    self.phase = "board_wait" if speech.on_board else "web_wait"
                    t.status = status
                else:
                    self.finish(t, status)
                return
            if status in READY and self.more:
                if self.intent >= 15:
                    self.finish(t, "task_limit")
                    return
                self.parts.insert(self.intent, key.goal)
            if status in READY and self.intent < len(self.parts):
                self.phase = "verifying"
                self.waiting_frame = clock()
                if status != "verified":
                    t.window = verified_window
                self.mark = self.candidate = None
            elif self.intent < len(self.parts):
                self.finish(t, "unverified_step" if status == "dispatched" else status)
            else:
                self.finish(t, status)

    def _resolve(self, text, partial=False):
        try:
            parts = commands(text)
            if not partial:
                from . import notes, papers
                # Bind the whole request before treating "then save" as a separate Ctrl+S.
                task = papers.openreview_task(text)
                if not task and not tasks.EXPLICIT.match(parts[0]) and not direct(parts[0]):
                    task = notes.edit_request(text)
                    if not task and not tasks.TYPE.fullmatch(parts[0]) and not tasks.SEARCH_WEB.fullmatch(parts[0]):
                        copy = papers.copies_abstract(text)
                        if getattr(self.device, "is_browser", lambda _: False)(self.current.window):
                            if copy or getattr(self.device, "research_page", lambda _: False)(self.current.window):
                                # The document reader still verifies the actual URL and paper ID.
                                task = papers.parse(text)
                        elif copy:
                            raise ValueError("unsupported_page")
                if task:
                    self._research(task)
                    return
            if partial and (len(parts) != 1 or pointer_intent(parts[0])[0] != "move"):
                return
            if any(PLAY.fullmatch(p) for p in parts[:-1]):
                raise ValueError("ambiguous_or_blocked")
            if len(parts) > 1 or PLAY.fullmatch(parts[-1]) or SEARCH.fullmatch(parts[0]):
                self.task_until = (self.current.endpoint or clock()) + 90
            self.parts = parts
            self._next(partial)
        except ValueError as exc:
            if not partial:
                self.finish(self.current, str(exc))

    def _research(self, task):
        from .notes import Edit
        if self.committed or self.commands.full():
            raise ValueError("executor_busy")
        t = self.current
        self.task_until = t.endpoint + 90
        self.owner = "local" if isinstance(task, Edit) else "browser"
        self.phase, self.intent = "executing", 1
        self.decision_at = t.tool = clock()
        self.decision_ms = round(1000*(t.tool - t.onset), 3)
        self.last_action = self.action_label = t.name = ("edit_document" if isinstance(task, Edit)
                                                        else "read_paper" if task.paper else "select_venue")
        self.steps_before = t.steps
        self.committed = self._snapshot(self.action_label)
        self.commands.put_nowait((self.committed, t, task))

    def _next(self, partial=False):
        t = self.current
        try:
            self.decision_at = clock()
            self.observe(self.screen.read())
            if not t.window or self.device.focus() != t.window or self.latest.window != t.window:
                raise ValueError("lost_focus")
            if not self.device.safe_video(self.latest):
                raise ValueError("unsafe_frame")
            if self.candidate:
                try:
                    self.candidate.validate(self.latest, self.timeline.epoch, clock())
                except ValueError as exc:
                    self.mark_error = str(exc)
                    self.mark = None
                else:
                    self.mark = self.candidate
                    t.mark_kind, t.mark_at = self.mark.kind, self.mark.at
                    t.mark_frame_at = self.mark.shot.at
            goal = self.parts[self.intent]
            if (not partial and not self.active_goal and self.stream_speech is None
                    and calculation.parse(tasks.EXPLICIT.sub("", goal))):
                self.intent += 1
                self.owner = "local"
                self._admit(self._snapshot(goal), Proposal("calculate", {}))
                return
            word_target = word.command(goal)
            if (not partial and word_target and not self.active_goal
                    and getattr(self.device, "is_word", lambda _: False)(t.window)):
                self.intent += 1
                self.owner = "local"
                self._admit(self._snapshot(goal), Proposal("word_control", {"target": word_target}))
                return
            if not partial and not self.active_goal and self.stream_speech is None:
                native = native_request(goal, self.device, t.window)
                if native:
                    self.intent += 1
                    self.owner = "local"
                    self._native_lookup(self._snapshot(goal), native)
                    return
            label = browser_label(goal)
            in_browser = label and getattr(self.device, "is_browser", lambda _: False)(t.window)
            if (desktop_actions.outcome_request(goal) and hasattr(self.device, "is_web_window")
                    and not self.device.is_web_window(t.window)):
                self.active_goal = goal
                in_browser = False
            if self.active_goal == goal:
                owner, proposal = "model", None
            else:
                try:
                    candidates = self.cache[1] if self.cache and not in_browser else ()
                    catalog = getattr(getattr(self.device, "apps", None), "catalog", None)
                    owner, proposal = route(goal, self.mark, t.token, candidates, catalog=catalog)
                except AmbiguousTarget as exc:
                    if partial:
                        return
                    if pointer_intent(goal)[0] == "click" and not self.args.allow_click:
                        raise ValueError("click_disabled")
                    distinct = len({(p.x, p.y) for p in exc.candidates}) >= 2
                    self.intent += 1
                    self._fallback(replace(self._snapshot(goal), frame=self.cache[0].frame),
                                   "ambiguous_target", exc.candidates if distinct else ())
                    return
            if self.stream_speech is not None:
                allowed = ("press_key",) if self.stream_speech.on_board else ("browser_history", "scroll")
                if owner != "local" or not proposal or proposal.name not in allowed:
                    raise ValueError("action_mismatch")
            if partial and (not proposal or proposal.name not in ("move", "move_to_mark")):
                return
            visual = owner != "local" or proposal.name in ("click_mark", "move_to_mark")
            if visual and not captured_after(self.latest, self.input_at):
                if not partial:
                    self.phase = "verifying"
                    self.waiting_frame = self.input_at
                return
            if owner != "local" and label and personal_label(goal) and not in_browser:
                raise ValueError("browser_required")
            if owner != "local" and in_browser:
                if not self.args.allow_click:
                    raise ValueError("click_disabled")
                owner = "browser"
            self.intent += 1
            self.owner = owner
            general = self.active_goal == goal or (
                owner == "model" and not PLAY.fullmatch(goal) and not SEARCH.fullmatch(goal)
                and not pointer_intent(goal)[0] and not tasks.PASSIVE.match(goal))
            if PLAY.fullmatch(goal):
                # Only use the board crop once the board is actually in front.
                general = not getattr(self.device, "on_board", lambda _: True)(t.window)
            elif general and len(self.parts) == 1 and self.final:
                # Speech normalization only serves the fast matcher. Restore the original
                # words, spacing and case for grounding a free-form goal.
                goal = self.final.strip(" 。.!！?？")
                self.parts[self.intent-1] = goal
            if general and tasks.SENSITIVE.search(goal):
                raise ValueError("ambiguous_or_blocked")
            self.active_goal = goal if general else None
            req = self._snapshot(goal, general=general)
            if owner == "local" and proposal.name == "switch_target":
                self._lookup(req, proposal.args)
            elif (owner == "local" and proposal.name == "switch_tab"
                  and proposal.args["target"].startswith("title:")):
                self._lookup(req, {"query": proposal.args["target"][6:], "scope": "tabs"})
            elif owner in ("model", "browser"):
                self.phase = "deciding"
                self.emit("action", "Locating  ·  "+label.upper() if owner == "browser" else "Inspecting the screen")
                self.pending = req
                self._launch("model", req, label if owner == "browser" else None)
            else:
                if owner == "precomputed" and not same_patch(self.cache[0].frame, req.frame, proposal.args):
                    self.cache = None
                    raise ValueError("target_changed")
                self._admit(req, proposal)
        except ValueError as exc:
            if not partial or self.intent:
                self.finish(t, str(exc))

    def _check(self, req):
        self.observe(self.screen.read())
        t = self.current
        if (not self.accepting or self.done.is_set() or req.generation != self.generation or
                req.turn != t.token or req.intent != self.intent):
            raise ValueError("stale_request")
        if req.scene != self.scene:
            raise ValueError("stale_scene")
        if req.viewport and self.device.game_region(t.window) != req.viewport:
            raise ValueError("stale_scene")
        if self.device.focus() != t.window or self.latest.window != t.window:
            raise ValueError("lost_focus")

    def _admit(self, req, proposal, *, control=None):
        t = self.current
        try:
            self._check(req)
            if (not isinstance(proposal, Proposal) or not isinstance(proposal.name, str)
                    or not isinstance(proposal.args, dict)):
                raise ValueError("invalid_proposal")
            name = proposal.name
            if self.owner == "model":
                check_proposal(name, proposal.args)
            if (self.owner == "model" and req.general and not req.desktop and not req.choices
                    and not req.app_choices and desktop_actions.outcome_request(req.goal)
                    and hasattr(self.device, "is_web_window") and not self.device.is_web_window(t.window)
                    and name not in (*DESKTOP_LOOKUPS, "stop", "done", "clarify")):
                raise ValueError("action_mismatch")
            if req.desktop:
                if name in ("stop", "clarify"):
                    self.finish(t, "ambiguous_window" if req.desktop.intent.window else "ambiguous_target")
                    return
                if name not in DESKTOP_TOOLS:
                    raise ValueError("invalid_proposal")
                req.desktop.bind(name, proposal.args)
            elif name in DESKTOP_TOOLS:
                raise ValueError("invalid_proposal")
            elif name in DESKTOP_LOOKUPS:
                if (not req.general or self.owner != "model" or req.choices or req.app_choices or
                        not hasattr(self.device, "desktop_snapshot") or self.device.is_web_window(t.window)):
                    raise ValueError("action_mismatch")
                intent = desktop_actions.inspect_goal(req.goal, proposal.args.get("query", ""))
                self._native_lookup(req, intent)
                return
            if req.app_choices:
                if name in ("stop", "clarify"):
                    self.finish(t, "app_ambiguous")
                    return
                if name != "launch_app" or not 0 <= proposal.args["index"] < len(req.app_choices):
                    raise ValueError("invalid_proposal")
                label = req.app_choices[proposal.args["index"]]
                self.device.apps.catalog.resolve(label)
                proposal = Proposal("open_application", {"name": label})
                name = proposal.name
            elif name == "find_app" and req.general and self.owner == "model" and not req.choices:
                if not tasks.application_request(req.goal):
                    raise ValueError("action_mismatch")
                catalog = getattr(getattr(self.device, "apps", None), "catalog", None)
                if not catalog:
                    raise ValueError("app_not_indexed")
                matches = catalog.find(proposal.args["query"])
                self.pending = replace(req, serial=next(self.serials), app_choices=matches,
                                       apps=matches, candidates=(), fallback="")
                self.emit("action", "Choosing an installed application")
                self._launch("model", self.pending)
                return
            candidate_label = pointer_intent(req.goal)[1] if self.owner == "precomputed" else ""
            if req.choices:
                if name in ("stop", "clarify") and not proposal.args:
                    self.finish(t, "ambiguous_switch" if name == "clarify" else "switch_missing")
                    return
                index = proposal.args.get("index")
                if (set(proposal.args) != {"index"} or type(index) is not int
                        or not 0 <= index < len(req.choices) or name != req.choices[index].action):
                    raise ValueError("invalid_proposal")
                choice = req.choices[index]
                if sum((c.label, c.action) == (choice.label, name) for c in req.choices) > 1:
                    raise ValueError("ambiguous_switch")
            elif req.general and self.owner == "model" and name in ("list_windows", "list_tabs"):
                self._lookup(req, switching.model_query(req.goal, name, proposal.args))
                return
            if req.fallback == "ambiguous_target":
                if name in ("stop", "clarify") and not proposal.args:
                    self.finish(t, "ambiguous_target")
                    return
                if name != "select_target" or not req.candidates:
                    raise ValueError("ambiguous_target")
            if ((req.general and name == "click_target") or
                    (req.fallback == "ambiguous_target" and name == "select_target")):
                index = proposal.args.get("index")
                if (set(proposal.args) != {"index"} or type(index) is not int
                        or not 0 <= index < len(req.candidates)):
                    raise ValueError("invalid_proposal")
                target = req.candidates[index]
                candidate_label = target.label
                verb = "click" if req.general else pointer_intent(req.goal)[0]
                proposal = Proposal(verb, {"x": target.x, "y": target.y})
                if not same_patch(req.frame, self.latest, proposal.args):
                    raise ValueError("target_changed")
                name = proposal.name
            if req.general and name == "done" and not proposal.args:
                self.active_goal = None
                if self.intent < len(self.parts):
                    self.phase = "verifying"
                    self.waiting_frame = clock()
                else:
                    self.finish(t, "goal_reached")
                return
            game = not req.general and bool(PLAY.fullmatch(req.goal))
            if game and name not in ("arrow", "stop"):
                raise ValueError("action_mismatch")
            if name == "arrow" and (not (game or req.general and tasks.GAME_INPUT.search(req.goal))
                                    or self.owner != "model" or
                                    set(proposal.args) != {"key"} or
                                    proposal.args["key"] not in ("up", "down", "left", "right")):
                raise ValueError("invalid_proposal")
            if name == "arrow" and proposal.args["key"] in self.avoid:
                if self.intent >= 15 or self.repeated:
                    raise ValueError("board_stalled")
                self.repeated += 1
                self.parts.insert(self.intent, req.goal)
                self.phase = "verifying"
                self.waiting_frame = clock()
                return
            if SEARCH.fullmatch(req.goal) and name not in ("scroll", "stop", "navigate"):
                raise ValueError("action_mismatch")
            if self.owner == "model" and not req.choices and not req.desktop:
                if req.general and name == "browser_history":
                    # A paraphrase can have a clear direction without being a local shortcut.
                    parts = commands(tasks.EXPLICIT.sub("", req.goal))
                    if not any(direction and proposal.args == {"direction": direction}
                               for direction in map(tasks.history_cue, parts)):
                        raise ValueError("action_mismatch")
                elif req.general and name in (*WEB, "open_application"):
                    tasks.grounded(req, name, proposal.args)
                elif name not in ("stop", "move", "scroll", "click", "navigate", "arrow"):
                    raise ValueError("invalid_proposal")
            intent, _ = pointer_intent(req.goal)
            if control is not None and (self.owner != "browser" or name != "click" or control.window != t.window):
                raise ValueError("target_changed")
            if (name in ("click", "click_mark") and intent != "click" and not req.general
                    and not (control is not None and personal_label(req.goal))):
                raise ValueError("click_not_requested")
            if self.owner == "model" and intent == "move" and name not in (
                    "move", "move_to_mark", "stop"):
                raise ValueError("action_mismatch")
            if self.owner == "model" and not req.desktop and intent == "click" and name not in ("click", "stop"):
                raise ValueError("action_mismatch")
            if req.choices or req.desktop:
                action = Action(name, proposal.args.copy())
            elif name in WEB:
                resolver = direct if name == "browser_history" else tasks.shortcut
                if self.owner == "local" and resolver(req.goal) != (name, proposal.args):
                    raise ValueError("action_mismatch")
                action = Action(name, proposal.args.copy())
            elif name == "calculate":
                if (self.owner != "local" or proposal.args or
                        not calculation.parse(tasks.EXPLICIT.sub("", req.goal))):
                    raise ValueError("action_mismatch")
                if self.device.enabled and not self.args.allow_click:
                    raise ValueError("click_disabled")
                self.task_until = self.task_until or (t.endpoint or clock()) + 20
                action = Action(name, {})
            elif name == "word_control":
                if (self.owner != "local" or not word.command(req.goal)
                        or proposal.args != {"target": word.command(req.goal)} or not self.device.is_word(t.window)):
                    raise ValueError("action_mismatch")
                if self.device.enabled and not self.args.allow_click:
                    raise ValueError("click_disabled")
                action = Action(name, proposal.args.copy())
            elif name in ("press_key", "switch_tab", "open_document"):
                if self.owner != "local" or direct(req.goal) != (name, proposal.args):
                    raise ValueError("action_mismatch")
                count = proposal.args.get("count", 1)
                if name == "press_key" and (proposal.args["key"] not in KEY_NAMES or not 1 <= count <= 20):
                    raise ValueError("invalid_arguments")
                action = Action(name, proposal.args.copy(), count)
            elif name == "arrow":
                if req.general and not self.device.is_browser(t.window):
                    raise ValueError("browser_required")
                action = Action("press_key" if req.general else "arrow", proposal.args.copy())
            else:
                action = self._action(t, name, proposal.args.copy())
            if control is not None:
                action = replace(action, control=control)
            elif name == "click" and candidate_label:
                if not self.cache or not captured_after(self.cache[0].frame, self.input_at):
                    raise ValueError("target_changed")
                action = replace(action, candidate=(candidate_label, self.cache[0].frame))
            self.more = (req.general and name != "stop") or (
                self.owner == "model" and name in ("arrow", "move", "scroll", "navigate")
                and (game or bool(SEARCH.fullmatch(req.goal)) or proposal.more is True))
            if (self.more or name in WEB) and self.task_until is None:
                self.task_until = (t.endpoint or clock()) + 90
            if req.general and self.intent >= 15 and name != "stop":
                raise ValueError("task_limit")
            if req.desktop:
                target = req.desktop.bind(name, action.args)
                # Only observable semantic progress permits a return to a previous control.
                signature = (req.goal, name, target.window.hwnd, target.identity,
                             action.args.get("operation"), target.state, req.desktop.context)
                if signature in self.tried:
                    raise ValueError("task_stalled")
                self.tried.add(signature)
            if req.general and name in (*WEB, "open_application", "click", "move", "switch_tab", "switch_window"):
                # Repeated scrolling and game moves have their own visual checks.
                scope = None if name in (*WEB, "open_application") else req.scene
                if req.choices:
                    signature = (req.goal, name, choice.window.hwnd, choice.tab.identity if choice.tab else ())
                else:
                    signature = (req.goal, scope, name, tuple(sorted(action.args.items())))
                if signature in self.tried:
                    raise ValueError("task_stalled")
                self.tried.add(signature)
            t.verify_change = action.name == "click" or req.general and name == "arrow"
            if ((SEARCH.fullmatch(req.goal) and name == "navigate") or
                    ((req.general or SEARCH.fullmatch(req.goal)) and action.count > 4)):
                raise ValueError("action_mismatch")
            self.device.check(action)
            if self.committed or self.commands.full():
                raise ValueError("executor_busy")
            self.phase = "executing"
            self.decision_ms = round((clock()-self.decision_at)*1000, 3)
            self.last_action = name
            if name == "click":
                source = "named" if control else "candidate" if action.candidate else "coordinate"
                self.click_info = {"click_source": source}
            self.action_label = name + " " + action.args["key"] if name in ("arrow", "press_key") else name
            if name == "window_control":
                self.action_label += " " + action.args["operation"]
            if name == "word_control":
                self.action_label += " " + action.args["target"]
            if name == "browser_history" or req.general and name in (
                    "click", "move", "navigate", "scroll", "open_site", "open_application"):
                self.action_label += " " + " ".join(str(v) for v in action.args.values())
            self.steps_before = t.steps
            self.cache = None
            self.committed = req
            if not t.tool:
                t.tool, t.name = clock(), name
            self.commands.put_nowait((req, t, action))
        except ValueError as exc:
            if str(exc) == "action_mismatch" and isinstance(proposal, Proposal):
                safe_name = proposal.name if proposal.name in (*WEB, "open_application", "navigate",
                    "press_key", "click", "move", "scroll", "list_windows", "list_tabs") else "other"
                self.log.write("proposal_rejected", dict(turn=t.token, request=req.serial,
                               action=safe_name, reason="action_mismatch"))
            self.finish(t, str(exc))

    def before_step(self, turn, frame, action, index):
        if index == 0:
            self._check(self.committed)
            if self.stream_speech is not None and self.stream_speech.on_board:
                if (action.name != "press_key" or action.count != 1
                        or action.args["key"] not in ("left", "right", "up", "down")
                        or not self.device.on_board(turn.window)):
                    raise ValueError("target_changed")
            if self.last_action == "click":
                self.click_info["check_frame_age_ms"] = round((clock() - self.latest.at)*1000, 3)
        elif self.device.focus() != turn.window:
            raise ValueError("lost_focus")
        if self.stream_speech is not None and not self.stream_speech.on_board:
            if action.name != "scroll" or not self._web_target(self.stream_speech):
                raise ValueError("target_changed")

    def _after_input(self):
        self.input_at = clock()
        self.cache = None
        self._abort("prepare")
        if refresh := getattr(self.screen, "request_frame", None):
            refresh()

    def before_verify(self, turn):
        if turn is self.current and not self.done.is_set():
            if self.device.enabled:
                if self.stream_speech is not None and self.stream_speech.on_board:
                    received = self.stream_times[self.intent-1]
                    self.log.write("board_key", dict(turn=turn.token, index=self.intent,
                                   transcript_to_dispatch_ms=round((clock()-received)*1000, 2)))
                self._after_input()
            self.phase = "verifying"

    async def _desktop_task(self, turn, action):
        if not isinstance(action, Action):
            from .papers import Task
            return await Task(self, turn, action).run()

        def current(window=None):
            return (self.accepting and self.current is turn and not self.done.is_set() and
                    self.ready.is_set() and clock() < self.deadline(turn) and
                    self.device.focus() == (turn.window if window is None else window) and not self.device.quit())

        await self.ready.wait()
        if not current():
            return "lost_focus"
        self._check(self.committed)
        if self.stream_speech is not None:
            if action.name != "browser_history" or not self._web_target(self.stream_speech):
                raise ValueError("target_changed")
        if self.committed.desktop or action.name == "calculate":
            ticket = self.committed

            def alive():
                return (self.accepting and self.current is turn and self.committed is ticket
                        and not self.done.is_set() and self.ready.is_set()
                        and clock() < self.deadline(turn) and not self.device.quit())

        if action.name == "calculate":
            plan = calculation.parse(tasks.EXPLICIT.sub("", ticket.goal))
            self.emit("action", "Windows Calculator" if self.device.enabled else "Preview  ·  Calculator")
            status, result = await self.device.calculate(turn, plan, current, alive, self.deadline(turn))
            if alive() and status == "verified":
                self.emit("answer", plan.expression + " = " + result)
            return status
        if self.committed.desktop:
            snapshot = self.committed.desktop
            target = snapshot.bind(action.name, action.args)
            prefix = "" if self.device.enabled else "Preview  ·  "
            self.emit("action", prefix + self.action_label + "  ·  " + target.label)
            return await self.device.desktop_action(turn, snapshot, action,
                                                    lambda: alive() and current(), alive)
        if self.committed.choices:
            choice = self.committed.choices[action.args["index"]]
            self.emit("action", ("Switch to  ·  " if self.device.enabled else "Preview  ·  ") + choice.label)
            return await self.device.switch_choice(turn, choice, current)
        if action.name == "word_control":
            target = action.args["target"]
            label = word.LABELS[target][-1]
            app = word.editor(turn.window)
            if not app:
                raise ValueError("lost_focus")
            self.log.write("office", dict(turn=turn.token, editor=app, control=target))
            summary = app + "  ·  " + label
            self.emit("action", ("" if self.device.enabled else "Preview  ·  ") + summary)
            result = await word.execute(self.device, turn, target, current, document=self.document)
            if result == "save_prompt":
                self.emit("action", summary + "  ·  Check the save dialog")
            elif current() and result in ("verified", "dispatched"):
                status = "Verified" if result == "verified" else "Shortcut sent"
                self.emit("action", summary + "  ·  " + status)
            return result
        if action.name in WEB:
            label = {"open_site": "Open website", "web_search": "Search the web",
                     "type_text": "Fill focused web field", "browser_history": "Browser"}[action.name]
            if action.name == "browser_history":
                label += " " + action.args["direction"]
            if action.name == "web_search":
                req = self.committed
                explicit = tasks.search.targeted(tasks.EXPLICIT.sub("", req.goal))
                if explicit and explicit[0] in tasks.search.PROVIDERS:
                    state = Environment(turn.window)
                else:
                    state = await self._environment(turn.window)
                if not current():
                    return "lost_focus"
                self._check(req)
                plan = self.session.search_plan(req, action.args["query"], state)
                action = replace(action, search_plan=plan)
                label += "  ·  " + plan.engine
                self.log.write("search_route", dict(turn=turn.token, engine=plan.engine, source=plan.source))
            self.emit("action", ("" if self.device.enabled else "Preview  ·  ") + label)
            result = await self.device.web_action(turn, action, current)
            if turn is self.current and not self.done.is_set() and result == "page_ready":
                if action.name == "open_site":
                    self.session.verified_page(turn.token, self.device.focus(), action.args["site"])
                elif action.name == "web_search" and action.search_plan.engine in tasks.search.PROVIDERS:
                    url = tasks.search.PROVIDERS[action.search_plan.engine].endpoint
                    self.session.verified_page(turn.token, self.device.focus(), url)
            return result
        if action.name == "switch_tab":
            target = action.args["target"]
            self.emit("action", ("Switch tab  ·  " if self.device.enabled else "Preview tab  ·  ")
                      + target.removeprefix("title:"))
            status, title = await self.device.switch_tab(turn, target, current)
            if self.current is turn and not self.done.is_set():
                self.emit("action", ("Selected  ·  " if self.device.enabled else "Preview  ·  ")+title)
            return status
        from pathlib import Path
        folders = getattr(self.args, "document_dirs", (Path.home()/"Documents", Path.home()/"Desktop"))
        path = await asyncio.to_thread(resolve_document, action.args, self.document,
                                       getattr(self.args, "notes_dir", "runs/notes"), folders)
        await self.ready.wait()
        if not current():
            return "lost_focus"
        self.emit("action", ("Opening  ·  " if self.device.enabled else "Preview  ·  ")+path.name)
        if not self.device.enabled:
            return "preview"
        status = await self.device.open_document(turn, path, current)
        if self.current is turn and not self.done.is_set() and status in ("document_ready", "dispatched"):
            self.document = path
            self.emit("opened_document", str(path))
        return status

    async def execute(self):
        while True:
            req, turn, action = await self.commands.get()
            if req is not self.committed:
                continue
            try:
                if isinstance(action, Action) and action.name not in ("switch_tab", "switch_window", "open_document", "word_control", "calculate", *WEB, *DESKTOP_TOOLS):
                    if action.name == "click" and action.mark is None and action.control is None:
                        async with asyncio.timeout(self.args.timeout):
                            target = await asyncio.to_thread(self.device.bind_click, turn, req.frame,
                                                             action, navigation=req.general)
                        if not isinstance(target, NamedControl) or target.window != turn.window:
                            raise ValueError("unsafe_target")
                        action = replace(action, control=target)
                    if action.name == "press_key":
                        if self.stream_speech is not None and self.stream_speech.on_board:
                            # The title alone can also match a search for "2048".
                            # Check the active game page without blocking audio.
                            confirm = getattr(self.device, "confirm_board", None)
                            if confirm:
                                async with asyncio.timeout(self.args.timeout):
                                    await asyncio.to_thread(confirm, turn.window)
                                if req is not self.committed:
                                    continue
                        key = action.args["key"].title()
                        self.emit("action", ("Press  ·  " if self.device.enabled else "Preview  ·  ")
                                  + key + (f" × {action.count}" if action.count > 1 else ""))
                    status = await self._perform(turn, req.frame, action)
                    if action.name == "press_key" and turn is self.current and not self.done.is_set():
                        if status == "verified":
                            self.emit("action", key + "  ·  Board changed")
                        elif status == "board_stalled":
                            self.emit("action", key + "  ·  Board unchanged. Try another direction.")
                        elif status == "dispatched":
                            self.emit("action", key + "  ·  Key sent to foreground app")
                else:
                    async with asyncio.timeout_at(asyncio.get_running_loop().time() +
                                                  max(0, self.deadline(turn)-clock())):
                        self.active_task = asyncio.create_task(self._desktop_task(turn, action))
                        try:
                            status = await self.active_task
                        except asyncio.CancelledError:
                            if asyncio.current_task().cancelling():
                                raise
                            continue
                        finally:
                            self.active_task = None
            except TimeoutError:
                status = "task_limit"
            except (ValueError, OSError) as exc:
                status = str(exc) if isinstance(exc, ValueError) and str(exc).isidentifier() else "os_error"
            except Exception as exc:
                self.log.write("action_error", {"error": type(exc).__name__})
                status = "document_error" if not isinstance(action, Action) else "os_error"
            window = self.device.focus()
            if req.choices and status == "verified" and window != req.choices[action.args["index"]].window.hwnd:
                status = "lost_focus"
            self.post(Event("executed", req, (status, window)))

    async def dispatch(self):
        try:
            while True:
                self.tick()
                if self.device.quit():
                    raise Shutdown()
                try:
                    _, _, event = await asyncio.wait_for(self.events.get(), .015)
                except TimeoutError:
                    continue
                self.handle(event)
        finally:
            self.accepting = False
            if self.voice:
                self.voice.cancel_review()
                self.voice.drop_prefix()
            self.cancel("session_closed")
            for job in list(self.jobs):
                job.cancel()
            await asyncio.gather(*self.jobs, return_exceptions=True)
