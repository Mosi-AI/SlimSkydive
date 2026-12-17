import argparse
import asyncio
import json
import os
from contextlib import AsyncExitStack, ExitStack
from pathlib import Path
import sys

from dotenv import load_dotenv

from .audio import microphone
from .control import Controller, Shutdown
from .metrics import Log, Turn, clock, summary


class Desktop:
    def __init__(self, screen, enabled, *, verify_moves=False, feedback=None, animate=True):
        from . import windows
        self.screen = screen
        self.win = windows
        self.enabled = enabled
        self.verify_moves = verify_moves
        self.move_target = None
        self.pending_visual = None
        self.pending_scroll = None
        self.feedback = feedback
        self.animate = animate
        self.apps = None

    def safe_video(self, frame):
        return True

    def focus(self):
        return self.win.foreground()

    def quit(self):
        return self.win.escape_down()

    def is_browser(self, window):
        from .browser import is_browser
        return is_browser(window)

    def is_web_window(self, window):
        from .winapps import browser_window
        return browser_window(window)

    def desktop_snapshot(self, window, serial, intent):
        from . import uia
        return uia.snapshot(window, serial, intent, getattr(self.apps, "catalog", None))

    async def desktop_action(self, turn, snapshot, action, current, alive):
        from . import uia
        return await uia.execute(turn, snapshot, action.name, action.args, self.enabled, current, alive)

    async def calculate(self, turn, plan, current, alive, deadline):
        from . import calculator_ui
        return await calculator_ui.execute(self, turn, plan, current, alive, deadline)

    def environment(self, window):
        from . import browser, winapps
        from .session import Environment
        if self.focus() != window:
            raise ValueError("lost_focus")
        is_web = winapps.browser_window(window)
        url, role = browser.page_context(window) if is_web else ("", "")
        if self.focus() != window:
            raise ValueError("lost_focus")
        return Environment(window, is_web, url, winapps.application_name(window), role)

    def is_word(self, window):
        from .word import is_word
        return is_word(window)

    def research_page(self, window):
        title = self.win.title(window).casefold()
        return "openreview" in title or "acl anthology" in title

    def on_board(self, window):
        return bool(window and self.is_browser(window) and "2048" in self.win.title(window))

    def on_web(self, window):
        from .winapps import browser_window
        return bool(window and browser_window(window) and not self.on_board(window))

    def confirm_board(self, window):
        """Only enable speculative arrow keys on the game opened by 'play 2048'."""
        from .browser import same_page
        from .reading import _document
        from .tasks import SITES
        game = "https://" + SITES["2048"] + "/"
        with _document(window, accepts=lambda url: same_page(game, url)) as (m, ui, _, _):
            focused = ui.GetFocusedElement()
            if not focused or focused.CurrentControlType == m.UIA_EditControlTypeId:
                raise ValueError("target_changed")

    def board_key(self, window, action):
        return (action.name == "arrow" or
                (action.name == "press_key" and action.args["key"] in ("left", "right", "up", "down")
                 and self.on_board(window)))

    def open_acl_collection(self):
        from .reading import ACL_COLLECTION
        os.startfile(ACL_COLLECTION)

    def locate_label(self, window, label, *, navigation=False):
        from .browser import locate
        return locate(window, label, self.screen.rect, navigation=navigation)

    def check_control(self, window, control):
        from .browser import check_control
        self.screen.refresh()
        check_control(window, control)

    def bind_click(self, turn, frame, action, *, navigation):
        from .browser import bind_click
        point = self.target(turn, frame, action)
        return bind_click(turn.window, point, action.args, navigation=navigation,
                          label=action.candidate[0] if action.candidate else "")

    async def browser_history(self, turn, direction, current):
        from . import browser, winapps
        from .shortcuts import HISTORY_KEYS
        window = turn.window
        if not isinstance(direction, str) or direction not in HISTORY_KEYS:
            raise ValueError("invalid_arguments")
        if not current():
            return "lost_focus"
        if not winapps.browser_window(window):
            raise ValueError("browser_required")
        if not self.enabled:
            return "preview"

        # A slow accessibility provider must not block speech or delay the key indefinitely.
        original_title = self.win.title(window)
        try:
            async with asyncio.timeout(.75):
                before = await asyncio.to_thread(browser.document_address, window)
        except TimeoutError:
            before = None
        if not current():
            return "lost_focus"
        if self.win.title(window) != original_title or not winapps.browser_window(window):
            return "target_changed"
        self.win.inject("press_key", {"key": HISTORY_KEYS[direction]}, window, None)
        sent = clock()
        turn.step_dispatch = sent
        turn.dispatch = turn.dispatch or sent
        turn.steps += 1
        if not before:
            return "history_unverified"

        # Never retry the key: a second dispatch could skip the intended page.
        previous = None
        try:
            async with asyncio.timeout(2):
                while current():
                    await asyncio.sleep(.08)
                    address = await asyncio.to_thread(browser.document_address, window)
                    if not current():
                        return "lost_focus"
                    if address and address != before and address == previous:
                        turn.window_ready = clock()
                        return "verified"
                    previous = address
        except TimeoutError:
            if not current():
                return "lost_focus"
            return "history_unchanged" if previous == before else "history_unverified"
        return "lost_focus"

    async def _search_in_place(self, turn, plan, query, current):
        from . import browser, winapps
        window = turn.window
        if not current() or not winapps.browser_window(window):
            raise ValueError("browser_required")
        if not self.enabled:
            return "preview"
        if plan.engine == "page":
            address = await asyncio.to_thread(browser.document_address, window)
            if address != plan.address or not current():
                raise ValueError("target_changed")
            self.win.inject("press_key", {"key": "ctrl+f"}, window, None)
            turn.dispatch = turn.dispatch or clock()
            turn.steps += 1
            for _ in range(10):
                await asyncio.sleep(.035)
                if not current():
                    return "interrupted"
                if await asyncio.to_thread(browser.document_address, window) != plan.address:
                    return "target_changed"
                matched = await asyncio.to_thread(browser.fill_find_bar, window, query, current)
                if matched is not None:
                    return "verified" if matched else "unverified_step"
            return "unsafe_field"
        sent, submitted = await asyncio.to_thread(browser.search_site, window, plan.address, query, current)
        turn.dispatch = turn.dispatch or sent
        turn.steps += 1
        if not submitted:
            return "unverified_step"
        from urllib.parse import unquote_plus
        from .search import host
        while clock() - sent < 5:
            await asyncio.sleep(.10)
            if not current():
                return "interrupted"
            url = await asyncio.to_thread(browser.document_address, window)
            if (url and url != plan.address and host(url) == host(plan.address)
                    and query.casefold() in unquote_plus(url).casefold() and current()):
                turn.window_ready = clock()
                return "page_ready"
        return "page_unverified"

    async def web_action(self, turn, action, current):
        from . import browser
        from .tasks import website, search_url
        if action.name == "browser_history":
            return await self.browser_history(turn, action.args["direction"], current)
        if action.name == "type_text":
            if (not self.is_browser(turn.window) or self.apps is None
                    or not self.apps.backend.ready(self.apps.browser())):
                raise ValueError("browser_required")
            if not self.enabled:
                return "preview"
            sent, matched = await asyncio.to_thread(browser.fill, turn.window, action.args["text"], current)
            turn.dispatch = turn.dispatch or sent
            turn.steps += 1
            return "verified" if matched else "unverified_step"

        plan = action.search_plan
        if plan and plan.engine in ("site", "page"):
            return await self._search_in_place(turn, plan, action.args["query"], current)
        url = (website(action.args["site"]) if action.name == "open_site"
               else search_url(action.args["query"], plan.engine if plan else None))
        app = self.apps.browser()
        if not self.enabled:
            return "preview"

        def launch():
            if plan and plan.address and browser.document_address(turn.window) != plan.address:
                raise ValueError("target_changed")
            if not current():
                raise ValueError("interrupted")
            self.apps.backend.browse(app, url)
            return clock()

        sent = await asyncio.to_thread(launch)
        turn.dispatch = turn.dispatch or sent
        turn.steps += 1
        while clock()-sent < 8:
            if turn.interrupted or self.quit():
                return "interrupted"
            window = self.focus()
            if window and self.apps.backend.ready(app):
                if await asyncio.to_thread(browser.page_ready, window, url):
                    if self.focus() != window or not self.apps.backend.ready(app):
                        return "lost_focus"
                    turn.window_ready = clock()
                    return "page_ready"
            elif window and window != turn.window:
                return "lost_focus"
            await asyncio.sleep(.10)
        return "page_unverified"

    def list_windows(self):
        from .winapps import list_windows
        return list_windows()

    def list_tabs(self, window):
        from .browser import list_tabs
        return list_tabs(window)

    async def switch_choice(self, turn, choice, current):
        from . import browser, winapps
        window, tab = choice.window, choice.tab
        dest = window.hwnd
        winapps.check_window(window)
        if not current():
            return "lost_focus"
        if not self.enabled:
            return "preview"
        if dest != turn.window:
            # A background tab may have closed while the model was deciding.
            if tab and tab not in await asyncio.to_thread(self.list_tabs, dest):
                return "target_changed"
            sent = clock()
            winapps.activate_window(window, current)
            turn.dispatch = turn.dispatch or sent
            turn.steps += 1
            while not current(dest) or self.win.user.IsIconic(dest):
                if self.focus() not in (turn.window, dest) or not (current() or current(dest)):
                    return "lost_focus"
                if clock() - sent >= 1.5:
                    return "app_focus_denied"
                await asyncio.sleep(.025)
            winapps.check_window(window)
        if tab:
            _, sent = await asyncio.to_thread(browser.select_tab, dest, tab, True, lambda: current(dest))
            if sent:
                turn.dispatch = turn.dispatch or sent
                turn.steps += 1
        winapps.check_window(window, same_title=tab is None)
        if not current(dest):
            return "lost_focus"
        turn.window_ready = clock()
        return "verified"

    async def switch_tab(self, turn, target, current):
        from .browser import select_tab
        if not self.is_browser(turn.window):
            raise ValueError("browser_required")
        title, sent = await asyncio.to_thread(select_tab, turn.window, target, self.enabled, current)
        if sent:
            turn.dispatch = turn.dispatch or sent
            turn.steps += 1
        return ("verified" if self.enabled else "preview"), title

    async def open_document(self, turn, path, current):
        if (path.suffix.casefold() != ".docx" or not path.is_file() or
                path.resolve() != path or path.is_symlink()):
            raise ValueError("document_missing")
        if not current():
            return "lost_focus"
        turn.dispatch = turn.dispatch or clock()
        os.startfile(str(path))
        turn.steps += 1
        start = clock()
        while clock()-start < 6:
            if turn.interrupted or self.quit():
                return "interrupted"
            active = self.focus()
            if active and self.win.document_active(active, path):
                turn.window_ready = clock()
                return "document_ready"
            await asyncio.sleep(.075)
        return "dispatched"

    def region(self, window):
        x, y, w, h = self.win.bounds(window)
        rect = self.screen.rect
        x, y = x-rect["left"], y-rect["top"]
        return max(0, x), max(0, y), min(rect["width"], x+w), min(rect["height"], y+h)

    def game_region(self, window):
        if (self.focus() != window or not self.is_browser(window)
                or "2048" not in self.win.title(window)):
            raise ValueError("board_missing")
        box = self.region(window)
        if box[2]-box[0] < 180 or box[3]-box[1] < 180:
            raise ValueError("board_missing")
        return box

    def check(self, action):
        from .shortcuts import BROWSER_KEYS
        if ((action.name == "switch_tab" and "target" in action.args) or (action.name == "press_key" and
                action.args["key"] in BROWSER_KEYS)) and not self.is_browser(self.focus()):
            raise ValueError("browser_required")
        if action.name in ("open_application", "open_site", "web_search") and self.apps is None:
            raise ValueError("app_action_disabled")

    def target(self, turn, frame, action):
        if action.control:
            if action.control.window != turn.window or self.focus() != turn.window:
                raise ValueError("lost_focus")
            # Keep the fresh-frame and pixel checks, then use the exact native center.
            self.screen.point(frame, turn.window, action.args["x"], action.args["y"],
                              bounds=action.control.bounds,
                              candidate=action.candidate[1] if action.candidate else None)
            return action.control.point
        if action.mark is not None:
            return self.screen.mark_point(action.mark, turn.window)
        if action.name in ("move", "click"):
            return self.screen.point(frame, turn.window, action.args["x"], action.args["y"])

    async def guide(self, turn, frame, action, current, deadline):
        from .motion import Cue, duration, glide
        point = self.target(turn, frame, action)
        origin = self.win.cursor() if point else None
        seconds = duration(origin, point, not self.enabled) if point and self.animate else 0
        detail = ""
        if action.name == "scroll":
            detail = f"Scroll {action.args['direction']} × {action.count}"
        elif action.name == "arrow":
            detail = f"2048  ·  {action.args['key'].title()}  ·  {turn.steps+1}"
        elif action.name == "press_key":
            detail = "Press " + action.args["key"].title()
            if action.count > 1:
                detail += f" × {action.count}"
        elif action.name == "navigate":
            detail = {"page_up": "Page up", "page_down": "Page down", "home": "Home",
                      "end": "End"}[action.args["key"]]
        cue = Cue(action.name, not self.enabled, origin, point, seconds, clock(), detail)
        self.feedback(cue)
        if seconds and self.enabled:
            await glide(self.win, turn.window, cue, current, deadline)

    def step(self, turn, frame, action):
        args = action.args
        point = self.target(turn, frame, action)
        if self.enabled:
            self.pending_visual = None
            board = self.board_key(turn.window, action)
            if (action.name == "press_key" and turn.board_only
                    and args["key"] in ("left", "right", "up", "down") and not board):
                raise ValueError("target_changed")
            if board:
                from .visual import sample, visually_changed
                box = self.game_region(turn.window)
                current = self.screen.read()
                original = sample(frame.pixels if action.name == "arrow" else current.pixels, box)
                if current.window != turn.window or visually_changed(original, sample(current.pixels, box)):
                    raise ValueError("target_changed")
                self.pending_visual = ("arrow", (box, original), clock())
            elif self.verify_moves and getattr(turn, "verify_change", False):
                from .visual import sample
                box = self.region(turn.window)
                self.pending_visual = ("change", (box, sample(self.screen.read().pixels, box), point), clock())
            elif (self.verify_moves and action.name in ("scroll", "navigate") and
                  self.is_browser(turn.window)):
                from .visual import sample
                if action.name == "scroll":
                    point = self.win.scroll_target(turn.window)
                box = self.region(turn.window)
                direction = args.get("direction") or ("up" if args["key"] in ("page_up", "home") else "down")
                original = sample(self.screen.read().pixels, box)
                if self.pending_scroll is None or self.pending_scroll[0] is not action:
                    self.pending_scroll = (action, original)
                self.pending_visual = ("scroll", (box, self.pending_scroll[1], original, direction), clock())
            self.win.inject("arrow" if board else action.name, args, turn.window, point)
            self.move_target = point if action.name == "move" else None
        elif not turn.steps:
            print(f"[preview] {turn.name} mark={action.mark.kind}" if action.mark else
                  f"[preview] {action.name} {args}", flush=True)

    async def verify(self, turn):
        if self.pending_visual is not None:
            from .visual import verify
            pending, self.pending_visual = self.pending_visual, None
            self.pending_scroll = None
            return await verify(self, turn, *pending)
        if self.verify_moves and self.move_target is not None:
            if self.win.foreground() != turn.window or self.win.cursor() != self.move_target:
                return "pointer_changed"
            return "verified"
        return "dispatched"


def options(argv=None):
    p = argparse.ArgumentParser(prog="openskidive")
    cmds = p.add_subparsers(required=True, dest="command")
    cmds.add_parser("doctor", help="Check local dependencies and devices, no network")
    apps = cmds.add_parser("apps", help="List or match local application commands without network or screen capture")
    app_input = apps.add_mutually_exclusive_group()
    app_input.add_argument("command_text", nargs="?", help="An exact command, e.g. 打开腾讯会议")
    app_input.add_argument("--stdin", action="store_true", help="Read one complete UTF-8 command per line")
    apps.add_argument("--execute", action="store_true", help="Activate or launch the matching application")
    stat = cmds.add_parser("report", help="Print P50/P95 for a single run")
    stat.add_argument("path", type=Path)
    run = cmds.add_parser("run", help="Live microphone + primary monitor. Preview by default")
    run.add_argument("--device", type=int, help="PortAudio input index, see doctor")
    run.add_argument("--execute", action="store_true", help="Allow actual desktop input")
    run.add_argument("--allow-click", action="store_true", help="Also expose left click")
    run.add_argument("--pointing", action=argparse.BooleanOptionalAction, default=True,
                     help="Align recent pointer gestures with speech and send visual hints (default on)")
    run.add_argument("--scheduler", action="store_true",
                     help="Separate Transcribe Live, local routing and one vision provider")
    run.add_argument("--decision", choices=("gemini", "qwen", "gpt"),
                     help="Vision provider for --scheduler. qwen/gpt send desktop images to the relay")
    run.add_argument("--transcribe-model", default="gemini-3.5-transcribe-live")
    run.add_argument("--precompute", action="store_true",
                     help="Prepare targets on scene changes, including while idle (--scheduler)")
    run.add_argument("--early-move", action="store_true",
                     help="Allow a matched mouse move on interim text (--scheduler)")
    bench = cmds.add_parser("bench", help="Isolated Windows scroll latency benchmark")
    bench.add_argument("--live", action="store_true", help="Use Gemini Live in place of the offline fixture")
    bench.add_argument("--relay", action="store_true",
                       help="Require a GPT-6.1 Terra Computer Use action on the isolated board")
    source = bench.add_mutually_exclusive_group()
    source.add_argument("--wav", type=Path, help="16 kHz mono PCM16 speech saying scroll down one step")
    source.add_argument("--mic", action="store_true", help="Use real microphone speech (requires --live)")
    bench.add_argument("--device", type=int, help="PortAudio input index for --mic")
    bench.add_argument("--count", type=int, default=5)
    interrupt = cmds.add_parser("interrupt", help="Offline barge-in probe, no window or desktop input")
    interrupt.add_argument("--count", type=int, default=10)
    interrupt.add_argument("--scheduler", action="store_true", help="Probe scheduled scroll cancellation")
    interrupt.add_argument("--wav", type=Path)
    interrupt.add_argument("--vad", type=int, default=2, choices=range(4))
    interrupt.set_defaults(silence_ms=500, timeout=10)
    for cmd in (run, bench):
        cmd.add_argument("--silence-ms", type=int, default=500, help="200..1500, multiples of 20")
        cmd.add_argument("--fps", type=int, default=15, help="Local screen capture rate (1-60)")
        cmd.add_argument("--vad", type=int, default=2, choices=range(4))
        cmd.add_argument("--timeout", type=float, help="Tool deadline (default 10s, 30s with --relay)")
    p.set_defaults(allow_click=False, execute=False, live=False, relay=False)
    args = p.parse_args(argv)
    if args.command == "run":
        if not args.scheduler and (args.decision or args.precompute or args.early_move):
            p.error("--decision, --precompute and --early-move require --scheduler")
        args.decision = args.decision or "gemini"
    if getattr(args, "count", 1) < 1:
        p.error("Count must be positive")
    if args.command == "bench" and args.mic and not args.live:
        p.error("--mic requires --live to recognize actual commands")
    if args.command in ("bench", "run"):
        if args.timeout is None:
            args.timeout = 30 if args.relay else 10
        if not (1 <= args.fps <= 60 and 200 <= args.silence_ms <= 1500 and args.silence_ms%20 == 0
                and 1 <= args.timeout <= 60):
            p.error("Invalid --fps, --silence-ms, --timeout or --count")
    args.model = os.environ.get("GEMINI_MODEL") or "gemini-4-live"
    return args


def doctor(key, args):
    import sounddevice as sd
    from .windows import Screen
    from .gemini import config
    config(pointing=True)
    print("Gemini SDK and tool schemas OK | model", args.model, "| key", "configured" if key else "missing")
    print("Audio inputs:")
    for i, d in enumerate(sd.query_devices()):
        if d["max_input_channels"]:
            print(i, d["name"])
    sd.check_input_settings(channels=1, samplerate=16000, dtype="int16")
    print("Default audio input supports 16 kHz mono PCM")
    with Screen(15) as screen:
        frame = screen.read()
        print("Primary screen:", (screen.rect["width"], screen.rect["height"]),
              "preview:", frame.preview().size, "JPEG bytes:", len(frame.jpeg()))


async def listen(ctrl):
    async with microphone(ctrl.args.device) as stream:
        if getattr(ctrl.args, "scheduler", False):
            ctrl.log.write("listening", {})
        print("Listening. Esc or Ctrl+C exits. Speak again to interrupt.", flush=True)
        bench = ctrl.args.command == "bench"
        if bench:
            print("请说“向下滚动一格”，等窗口变色再说下一条。", flush=True)
        async for frame in stream:
            if bench and len(ctrl.log.rows) >= ctrl.args.count:
                return
            ctrl.feed(frame)


async def local_apps(args):
    from .winapps import registry
    started = clock()
    apps = await asyncio.to_thread(registry)
    labels = sorted(apps.catalog.labels)
    print(f"Indexed {len(labels)} applications in {(clock()-started)*1000:.0f} ms", flush=True)
    if args.stdin:
        if hasattr(sys.stdin, "reconfigure"):
            sys.stdin.reconfigure(encoding="utf-8-sig")
        status = 0
        for line in sys.stdin:
            if line.strip():
                try:
                    status |= await local_command(apps, line.strip(), args.execute)
                except (ValueError, OSError) as exc:
                    print(str(exc) if isinstance(exc, ValueError) else "os_error", flush=True)
                    status = 1
        return status
    if not args.command_text:
        print(" / ".join(labels))
        return 0
    return await local_command(apps, args.command_text, args.execute)


async def local_command(apps, text, execute):
    from .apps import from_command
    start = clock()
    name = from_command(text)
    turn = Turn("local", start, start, 0, start, name="open_application")
    status = await apps.open(name, turn, execute, lambda: True, deadline=start + 10)
    print(f"{turn.app_route} / {status} | local command to result {(clock()-start)*1000:.2f} ms",
          flush=True)
    if turn.dispatch:
        print(f"command -> dispatch {(turn.dispatch-start)*1000:.2f} ms")
    if turn.window_ready:
        print(f"command -> foreground {(turn.window_ready-start)*1000:.2f} ms", flush=True)
    return int(status not in ("preview", "app_ready", "app_already_active"))


async def run_tasks(ctrl, transport, chunks):
    async with asyncio.TaskGroup() as group:
        jobs = [group.create_task(fn(transport)) for fn in (ctrl.send_audio, ctrl.video, ctrl.execute)]
        jobs.extend([group.create_task(ctrl.monitor()), group.create_task(transport.receive())])
        if ctrl.args.command == "bench":
            from .bench import benchmark
            jobs.append(group.create_task(ctrl.device.pump()))
        try:
            async with asyncio.timeout(5):
                while not ctrl.screen.sent:
                    await asyncio.sleep(.01)
            if chunks:
                await benchmark(ctrl, chunks)
            else:
                await listen(ctrl)
        finally:
            ctrl.accepting = False
            ctrl.cancel("session_closed")
            for job in jobs:
                job.cancel()


async def scheduled_run(args, key, screen, device, log):
    from google import genai
    from .providers import Vision, transcribe
    from .scheduler import Scheduler

    async with genai.Client(api_key=key, http_options={"api_version": "v1beta"}).aio as client:
        brain = Vision(client, args)
        ctrl = Scheduler(args, screen, device, log, brain)
        try:
            async with asyncio.TaskGroup() as group:
                jobs = [group.create_task(ctrl.dispatch()), group.create_task(ctrl.execute()),
                        group.create_task(transcribe(ctrl, client))]
                try:
                    await listen(ctrl)
                finally:
                    ctrl.accepting = False
                    ctrl.cancel("session_closed")
                    for job in jobs:
                        job.cancel()
        except* Shutdown:
            pass
        finally:
            await brain.close()
            summary(log.rows)
    return 0


async def run(args, key, *, log_factory=Log):
    from .windows import Screen
    is_bench = args.command == "bench"
    offline = is_bench and not args.live
    if not offline and not key:
        raise RuntimeError("Missing GEMINI_API_KEY. Configure .env or use bench without --live.")
    mode = ("offline" if offline else "gemini") + ("-bench" if is_bench else "-desktop")
    relay = None
    relay_settings = {}
    if not is_bench and args.scheduler:
        mode = "scheduler-desktop"
        relay_settings.update(app_goals=True, calculator_verification=True)
        relay_settings.update(asr=args.transcribe_model, decision=args.decision,
                              precompute=args.precompute, early_move=args.early_move)
    if is_bench and args.relay:
        from .relay import Relay, MODEL, REASONING
        relay = Relay()
        mode = "relay-bench" if offline else "gemini-relay-bench"
        relay_settings = {"relay_model": MODEL, "reasoning": REASONING}
    log = log_factory(mode, dict(model=None if offline else args.model, silence_ms=args.silence_ms,
                         fps=args.fps, vad=args.vad, timeout_s=args.timeout,
                         audio="mic" if not is_bench or args.mic else "wav",
                         execute=args.execute, allow_click=args.allow_click,
                         pointing=not is_bench and args.pointing, **relay_settings))
    chunks = None
    with ExitStack() as stack:
        if is_bench:
            from .bench import Board, Offline, fixture
            if not args.mic:
                chunks = fixture(args.wav)
            device = stack.enter_context(Board())
            screen = stack.enter_context(Screen(args.fps, device.rect))
            device.screen = screen
        else:
            from .winapps import registry
            indexing = asyncio.get_running_loop().run_in_executor(None, registry)
            if args.scheduler:
                target = "Gemini Live" if args.decision == "gemini" else f"relay ({args.decision})"
                print(f"Microphone -> Transcribe Live. Transcript and primary screen -> {target}.")
                if args.precompute:
                    print("Background screen analysis enabled, including while idle.")
            else:
                print("Sending microphone speech and primary screen to Gemini Live.")
            print("DESKTOP INPUT ENABLED" if args.execute else "PREVIEW ONLY")
            if args.pointing and not args.scheduler:
                print("Pointer hints ON: 3 s local history, gesture coordinates and marked image to Gemini.")
            screen = stack.enter_context(Screen(args.fps, pointing=args.pointing))
            device = Desktop(screen, args.execute, verify_moves=args.scheduler,
                             feedback=getattr(args, "feedback", None), animate=getattr(args, "animate", True))
            if args.scheduler:
                device.apps = await indexing
                return await scheduled_run(args, key, screen, device, log)
        ctrl = Controller(args, screen, device, log, relay=relay)
        async with AsyncExitStack() as network:
            if offline:
                print("Scripted speech intent + online Terra." if relay else
                      "OFFLINE: scripted tool response. No speech recognition or cloud inference.")
                transport = Offline(ctrl)
            else:
                from .gemini import connect
                transport = await network.enter_async_context(connect(ctrl, key))
            if not is_bench:
                device.apps = await indexing
                print(f"Indexed {len(device.apps.catalog.labels)} local applications", flush=True)
            try:
                await run_tasks(ctrl, transport, chunks)
            except* Shutdown:
                pass
            finally:
                summary(log.rows)
    if is_bench and (len(log.rows) != args.count or any(row["status"] != "verified" for row in log.rows)):
        return 1
    return 0


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    load_dotenv(Path.cwd()/".env")
    args = options()
    key = os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY")
    if args.command == "report":
        rows = [json.loads(s) for s in args.path.read_text(encoding="utf-8").splitlines()]
        print(rows[0])
        summary([r for r in rows if r["event"] == "turn"])
        return 0
    if sys.platform != "win32":
        raise SystemExit("Windows required for desktop control")
    try:
        if args.command == "doctor":
            doctor(key, args)
            return 0
        if args.command == "apps":
            return asyncio.run(local_apps(args))
        if args.command == "interrupt":
            from .bench import interruption_trials
            return asyncio.run(interruption_trials(args))
        return asyncio.run(run(args, key))
    except KeyboardInterrupt:
        return 130
    except Exception as err:
        while isinstance(err, ExceptionGroup):
            err = err.exceptions[0]
        msg = str(err) or "Operation timed out. Check network, audio input or test-window visibility."
        if key:
            msg = msg.replace(key, "<redacted>")
        print(f"{type(err).__name__}: {msg}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
