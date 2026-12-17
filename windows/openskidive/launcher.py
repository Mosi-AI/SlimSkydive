"""Local Windows test panel. Opening the panel does not start a session."""
import asyncio
import ctypes
from ctypes import wintypes
import os
from pathlib import Path
import queue
import threading
import tkinter as tk
from tkinter import filedialog, messagebox

from dotenv import dotenv_values, load_dotenv

from . import __main__ as cli
from .metrics import Log, clock
from .motion import Cue
from .overlay import Overlay
from .studio import Art, Studio, BG, DARK, TEAL, MUTED, PURPLE, HEIGHT, WIDTH


TITLE = "OpenSkidive · Voice Studio · Phase 1+2"
ROOT = Path(__file__).resolve().parents[1]
MODE_FILE = ROOT / "runs" / "studio-access.txt"
MODELS = ("Gemini Live", "Qwen3-VL-Plus", "GPT-6.1 Terra")
MODES = ("Preview", "Live control without clicks", "Live control with left clicks")
ACTIONS = {"scroll": "Scroll", "navigate": "Navigate", "open_application": "Open app",
           "calculate": "Calculate and verify",
           "window_control": "Window control", "invoke_element": "Invoke control",
           "select_element": "Select item", "expand_element": "Expand", "collapse_element": "Collapse",
           "set_value": "Fill field", "toggle_element": "Toggle switch",
           "open_site": "Open website", "web_search": "Search the web", "type_text": "Fill field",
           "open_document": "Open document", "switch_tab": "Switch tab", "press_key": "Keyboard",
           "switch_window": "Switch window", "browser_history": "Browser history",
           "edit_document": "Word edit", "word_control": "Word control",
           "read_paper": "Paper", "select_venue": "Select venue",
           "move": "Move pointer", "move_to_mark": "Move to mark",
           "click": "Click", "click_mark": "Click mark", "stop": "Stop", "arrow": "2048 move"}
RESULTS = {"verified": "Verified", "preview": "Preview", "dispatched": "Input sent",
           "goal_reached": "Model reports goal reached", "page_ready": "Web page open",
           "page_unverified": "Could not verify the destination. Check the browser.",
           "history_unchanged": "Page unchanged. This tab may have no further history.",
           "history_unverified": "History key sent. Could not verify the page change.",
           "invalid_site": "Use an HTTPS domain or ask for a web search.",
           "task_stalled": "Repeated step stopped. Give a new direction.",
           "unsafe_target": "Choose a safe, accessible target.",
           "unsafe_field": "Choose an empty, non-sensitive field.",
           "document_ready": "Document open", "document_missing": "Word file not found. Use Choose Word file.",
           "ambiguous_document": "Several files match. Choose a Word file first.",
           "invalid_document": "Say the document name without a path.",
           "browser_required": "Switch to a browser first.", "tab_missing": "Tab not found in this window.",
           "word_control_missing": "This Word or WPS control is unavailable.",
           "save_prompt": "Save needs your input. Check the document window.",
           "word_unverified": "Word did not confirm the change. Check the active document.",
           "tab_unavailable": "Could not read the browser tab strip.",
           "window_unavailable": "Could not read open windows.",
           "switch_missing": "No matching open tab or window. Try part of its title.",
           "ambiguous_switch": "Multiple matches. Say a more specific title or the tab number.",
           "only_tab": "This browser window has only one tab.",
           "ambiguous_tab": "Multiple tabs match. Say the tab number.",
           "tab_unverified": "Could not verify the selected tab.",
           "browser_challenge": "Complete the browser check, then repeat.",
           "unsupported_page": "Open OpenReview or ACL Anthology first.",
           "page_loading": "Waiting for page content timed out.",
           "paper_missing": "No matching paper on this page.",
           "abstract_missing": "No readable abstract found.",
           "analysis_failed": "Could not verify the Chinese analysis and highlights. No file saved.",
           "acl_unavailable": "No public ACL main paper found on OpenReview. Try another year.",
           "document_changed": "The selected Word file changed. No copy saved.",
           "choose_document": "Choose a Word file first.",
           "text_not_found": "Text not found in the document.",
           "complex_text": "Cannot safely edit this Word field.",
           "document_error": "Could not verify the Word file.",
           "summary_failed": "Abstract saved. Summary unavailable.",
           "copy_saved": "Abstract saved. Use Open document if the copy did not appear.",
           "app_ready": "Window ready", "app_already_active": "App already in focus",
           "interrupted": "Interrupted", "stale_scene": "Screen changed. Try again.",
           "lost_focus": "Active window changed", "click_disabled": "Clicks are disabled",
           "unknown_mark": "Point to the target again", "target_changed": "Target changed",
           "scheduler_timeout": "Timed out", "ambiguous_target": "Multiple targets match",
           "ambiguous_or_blocked": "Command unclear or blocked", "asr_error": "Transcription failed",
           "model_error": "No valid action returned", "unverified_step": "Previous action unverified",
           "pointer_changed": "Pointer moved", "user_input": "Manual input detected",
           "pointer_outside_window": "Bring the page into view",
           "scroll_unchanged": "No visible scroll. Check the page or its edge.",
           "board_missing": "Show the full 2048 board in the active browser",
           "board_stalled": "Board unchanged. Check the game and try again.",
           "direction_unchanged": "Board unchanged. Try a different direction.",
           "app_focus_denied": "Windows did not switch apps. Bring the target window forward.",
           "task_limit": "Task limit reached. Give a new command to continue.",
           "not_command": "No clear command. Check the transcript.",
           "stopped": "Stopped",
           "incomplete": "Command incomplete. Please repeat.",
           "asr_timeout": "No final transcript. Please repeat.",
           "speech_too_long": "Voice input too long. Try a shorter command.",
           "target_outside_window": "Target outside the active window",
           "app_not_indexed": "App unavailable", "app_ambiguous": "Multiple apps match",
           "app_launch_failed": "Windows could not activate the installed application.",
           "window_missing": "No matching application window is open.",
           "window_unverified": "Window request sent. Check the window or save prompt.",
           "window_dialog": "Window is waiting for your decision. Check the dialog.",
           "window_denied": "Windows declined the window request.",
           "ambiguous_window": "Multiple or unclear windows. Select one and say current window.",
           "desktop_unavailable": "Could not inspect desktop controls.",
           "calc_not_active": "Switch to Calculator or say 'use Calculator' to open it.",
           "calc_unavailable": "Check the Windows Calculator controls and mode.",
           "calc_in_progress": "Calculator has unfinished input. Finish or clear it first.",
           "calc_unverified": "Could not confirm the result. Check Calculator.",
           "calc_divide_zero": "Division by zero. No input sent.",
           "calc_unsupported": "Try a shorter calculation or split mixed operations.",
           "unsupported_control": "This operation is unavailable on the selected control.",
           "search_context_lost": "Could not verify the active page. Name the search engine.",
           "search_unavailable": "This page has no accessible search field.",
           "invalid_search_engine": "Check OPENSKIDIVE_SEARCH_ENGINE.",
           "click_not_requested": "No explicit click command recognized",
           "voice_check": "I hear you. Try saying Page down.",
           "label_not_found": "No visible match. Bring the target into view and try again.",
           "label_unavailable": "Could not read the active window",
           "action_mismatch": "The proposed action did not match your command",
           "invalid_proposal": "Unsupported action", "stale_mark": "Point again",
           "outside_turn": "Command expired", "stale_screen": "Screen changed. Try again."}


def load_config():
    local = ROOT / ".env"
    if local.is_file():
        load_dotenv(local)
    elif source := os.getenv("OPENSKIDIVE_ENV_FILE"):
        # Only the separate launch script opts into reading a sibling configuration.
        config = dotenv_values(source)
        for key in ("GEMINI_API_KEY", "GOOGLE_API_KEY", "GEMINI_MODEL", "RELAY_BASE_URL",
                    "RELAY_API_KEY", "RELAY_ASR_WS_URL", "HTTPS_PROXY", "HTTP_PROXY",
                    "ALL_PROXY", "NO_PROXY", "OPENSKIDIVE_SEARCH_ENGINE"):
            if config.get(key):
                os.environ.setdefault(key, config[key])


def flags(model=0, mode=0, prepare=False):
    argv = ["run", "--scheduler", "--decision", ("gemini", "qwen", "gpt")[model]]
    if mode in (1, 2):
        argv.append("--execute")
    # A dry-run click only highlights the intended point. It never injects input.
    if mode in (0, 2):
        argv.append("--allow-click")
    if prepare:
        argv.append("--precompute")
    return argv


class Panel:
    def __init__(self, root):
        self.root = root
        self.messages = queue.Queue()
        self.worker = self.loop = self.task = None
        self.stopping = self.closing = False
        self.model = self.mode = 0
        self.auto_hidden = False
        self.caption = self.action = self.answer = ""
        self.document = None
        self.level = 0.
        self.mic_on = False
        try:
            self.mode = {"1": 1, "2": 2}.get(MODE_FILE.read_text(encoding="ascii").strip(), 0)
        except (OSError, UnicodeError):
            pass
        self.prepare = False
        self.animate = True
        self.demo_exit = None
        self.phase = "Idle"
        root.title(TITLE)
        root.protocol("WM_DELETE_WINDOW", self.close)
        root.bind("<Escape>", lambda e: self.stop())
        scale = min(root.winfo_fpixels("1i")/96, (root.winfo_screenheight()-96) / HEIGHT,
                    (root.winfo_screenwidth()-40) / WIDTH)
        ui = self.ui = Studio(root, scale)
        try:
            self.overlay = Overlay(root)
        except OSError:
            self.overlay = None

        def segment(y, name):
            return [ui.tile(40+i*144, y, 136, 36, "white", lambda i=i: self.choose(name, i))
                    for i in range(3)]

        self.models = segment(263, "model")
        self.modes = segment(338, "mode")
        self.prediction = ui.tile(34, 400, 200, 46, "white", lambda: self.choose("prepare", not self.prepare))
        self.motion = ui.tile(260, 400, 210, 46, "white", lambda: self.choose("animate", not self.animate))
        self.status = ui.tile(355, 19, 127, 28, BG)
        self.headline = ui.tile(44, 80, 212, 69, DARK)
        self.demo = ui.tile(44, 156, 129, 32, DARK, self.demonstrate)
        self.start_button = ui.tile(22, 470, 307, 47, BG, self.toggle)
        self.offline = ui.tile(341, 470, 141, 47, BG, lambda: self.start(True))
        self.notice = ui.tile(22, 520, 460, 42, BG)
        self.metric = ui.tile(260, 574, 202, 22, "white")
        self.choose_doc = ui.tile(22, 731, 162, 34, BG, self.pick_document)
        self.clear_doc = ui.tile(191, 731, 115, 34, BG, self.clear_document)
        self.show_doc = ui.tile(313, 731, 169, 34, BG, self.show_document)
        self.transcript = tk.Label(root, text="Waiting for speech", fg="#5945D2", bg="white",
                                   anchor="w", font=("Segoe UI Semibold", -ui.px(13)))
        self.transcript.place(x=ui.px(40), y=ui.px(599), width=ui.px(424), height=ui.px(23))
        self.lines = tk.Text(root, state="disabled", relief="flat", borderwidth=0, highlightthickness=0,
                             font=("Segoe UI", -ui.px(13)), fg="#51576F", bg="white",
                             wrap="word", spacing3=ui.px(3), padx=0, pady=0)
        self.lines.place(x=ui.px(40), y=ui.px(629), width=ui.px(424), height=ui.px(77))
        self.render()
        self.timing()
        self.note("App goals + Calculator ready. Mic and screen capture are off.")
        self.note("Choose Live to control pages. Preview only shows proposed actions."
                  if not self.mode else "Live access requires confirmation each time you start.")
        if not self.overlay or not self.overlay.excluded:
            self.note("Overlay disabled during sessions to keep it out of screenshots.")
        root.after(16, self.poll)

    def pick_document(self):
        if self.worker:
            return
        path = filedialog.askopenfilename(parent=self.root, title="Choose a Word document to copy",
                                          filetypes=[("Word documents", "*.docx")])
        if path and Path(path).suffix.lower() == ".docx":
            self.document = Path(path)
            self.note("Editing a copy of " + self.document.name)
            self.render()

    def clear_document(self):
        self.document = None
        self.note("The next abstract will go into a new Word file.")
        self.render()

    def show_document(self):
        if self.document and self.document.is_file():
            os.startfile(str(self.document))

    def timing(self, ms=None):
        art = Art(202, 22, "white")
        text = f"Decision  {ms:.0f} ms" if ms is not None else "Press Esc to stop"
        art.text(201, 10, text, 11, PURPLE if ms is not None else MUTED, anchor="rm")
        self.ui.set(self.metric, art)

    def render(self):
        ui = self.ui
        busy = self.worker is not None
        for i, button in enumerate(self.models):
            ui.button(button, MODELS[i], selected=self.model == i, icon=("spark", "orbit", "cube")[i],
                      disabled=busy and self.model != i)
        for i, button in enumerate(self.modes):
            ui.button(button, ("Preview", "Live · No clicks", "Live · Allow clicks")[i],
                      selected=self.mode == i, disabled=busy and self.mode != i)
        ui.button(self.prediction, "Precompute targets", "switch", self.prepare, disabled=busy)
        ui.button(self.motion, "Smooth motion", "switch", self.animate, disabled=busy)
        ui.button(self.demo, "Cursor demo", "demo", icon="play", disabled=busy or not self.overlay)
        ui.button(self.start_button, "Stop session" if busy else ("Start live control" if self.mode else "Start voice preview"),
                  "stop" if busy else "start", icon="stop" if busy else "mic")
        ui.button(self.offline, "Offline test", "secondary", disabled=busy)
        ui.button(self.choose_doc, "Choose Word file", "secondary", disabled=busy)
        ui.button(self.clear_doc, "New note", disabled=busy or not self.document)
        ui.button(self.show_doc, "Open document", selected=bool(self.document), disabled=not self.document)
        notice = Art(460, 42, BG)
        recipient = "Gemini Live" if not self.model else "the relay"
        notice.text(230, 11, f"Gemini transcribes audio. Text and screen images go to {recipient} as needed.", 11, MUTED, anchor="mm")
        notice.text(230, 28, "Precompute also uploads screen changes while idle. Charges may apply." if self.prepare else
                    "Cloud usage may incur charges. Close sensitive windows first.", 11, "#995018" if self.prepare else MUTED, anchor="mm")
        ui.set(self.notice, notice)
        self.header(self.phase)

    def header(self, phase):
        self.phase = phase
        busy = self.worker is not None
        color = TEAL if busy and not self.stopping else MUTED
        state = Art(127, 28, BG)
        state.rect(31, 0, 96, 28, 14, "#DDF6EF" if color == TEAL else "#E9EBF4")
        state.rect(45, 10, 8, 8, 4, color)
        state.text(86, 13, "Decoding" if phase == "Transcribing" else phase, 12, color, True, "mm")
        self.ui.set(self.status, state)
        title = Art(212, 69, DARK)
        detail = "Preview only · No input" if not self.mode else MODES[self.mode]
        if phase == "Testing":
            detail = "Offline · No cloud access"
        for i, size in enumerate((5, 11, 16, 8, 12, 5)):
            title.rect(i*4, 17-size/2, 2, size, 1, "#82F4E1")
        title.text(34, 16, detail, 12, "#C2C5EF")
        title.text(0, 48, {"Hearing": "Hearing you…", "Transcribing": "Transcribing…",
                           "Starting": "Starting mic…", "Testing": "Testing interrupts",
                           "Stopping": "Ending session…", "Working": "Processing…"}.get(
                               phase, "Point and speak"), 22, "#FAFAFF", True)
        self.ui.set(self.headline, title)

    def choose(self, name, value):
        if not self.worker:
            setattr(self, name, value)
            self.render()

    def demonstrate(self):
        if self.worker or not self.overlay:
            return
        self.end_demo()
        self.ui.surface.configure(image=self.ui.clean)
        x, y = self.root.winfo_rootx(), self.root.winfo_rooty()
        dest = x+self.ui.px(377), y+self.ui.px(126)
        origin = x+self.ui.px(106), y+self.ui.px(172)
        self.overlay.play(Cue("demo", True, origin, dest, .58, detail="Click"))
        self.demo_exit = self.root.after(1750, self.end_demo)
        self.note("Violet previews actions. Teal shows live control.")

    def end_demo(self):
        if self.demo_exit:
            self.root.after_cancel(self.demo_exit)
            self.demo_exit = None
            self.ui.surface.configure(image=self.ui.background)
            self.overlay.hide()

    def note(self, text):
        self.lines.configure(state="normal")
        self.lines.insert("end", ("" if self.lines.index("end-1c") == "1.0" else "\n") + text)
        if int(self.lines.index("end-1c").split(".")[0]) > 120:
            self.lines.delete("1.0", "11.0")
        self.lines.yview_moveto(1)
        self.lines.configure(state="disabled")

    def toggle(self):
        if self.worker:
            self.stop()
        else:
            self.start(False)

    def start(self, offline):
        if self.worker:
            return
        self.end_demo()
        if not offline and self.mode and not messagebox.askokcancel(
                "Enable live control?", f"{MODES[self.mode]}.\nVoice commands will control your desktop. "
                "Goals can open, close or arrange windows, use desktop controls, search and fill empty fields. "
                "Word edits create new files in runs/notes. Press Esc to stop.",
                default="cancel", parent=self.root):
            return
        if not offline:
            try:
                MODE_FILE.parent.mkdir(exist_ok=True)
                MODE_FILE.write_text(str(self.mode), encoding="ascii")
            except OSError:
                self.note("Could not save your access selection.")
        if self.overlay:
            self.overlay.hide()
        self.stopping = False
        self.phase = "Testing" if offline else "Starting"
        self.timing()
        self.note("Running 3 offline interruption tests…" if offline else f"Starting {MODELS[self.model]}  ·  {MODES[self.mode]}")
        argv = (["interrupt", "--scheduler", "--count", "3"] if offline else
                flags(self.model, self.mode, self.prepare))
        self.worker = threading.Thread(target=self.work, args=(argv,), daemon=True)
        self.render()
        self.worker.start()

    def work(self, argv):
        put = self.messages.put
        live = "--execute" in argv

        class PanelLog(Log):
            def write(self, event, data):
                super().write(event, data)
                if event == "listening":
                    put(("ready", "Live control on. Press Esc to stop." if live else
                         "Preview only. Stop and choose Live for real input."))
                elif event == "decision":
                    source = {"local": "Local", "model": "Model", "precomputed": "Precomputed",
                              "browser": "Browser"}[data["owner"]]
                    name = ACTIONS.get(data["action"], data["action"])
                    if data["action"] == "window_control":
                        name += "  ·  " + data.get("operation", "").title()
                    put(("metric", data["decision_ms"]))
                    put(("note", f"{source}  ·  {name}"))
                    if data["action"] == "open_application" and data["status"] in (
                            "preview", "app_ready", "app_already_active"):
                        put(("cue", Cue("app", data["status"] == "preview", started=clock(), detail=name)))
                elif event == "turn":
                    status = data["status"]
                    result = RESULTS.get(status, status.replace("_", " ").capitalize())
                    if status in ("interrupted", "session_closed", "escape", "stopped"):
                        put(("clear", None))
                    elif status not in ("preview", "dispatched", "verified", "app_ready", "document_ready",
                                        "app_already_active", "page_ready", "goal_reached"):
                        put(("cue", Cue("notice", False, started=clock(), detail=result)))
                    put(("listening", None))
                    latency = data.get("end_to_dispatch_ms")
                    timing = f"  ·  Speech to input {latency:.0f} ms" if latency is not None else ""
                    put(("note", f"Turn {data['turn']}  ·  {result}{timing}"))
                elif event in ("asr_error", "provider_error"):
                    if data.get("stage") == "interpret" and data.get("reason") != "provider_failure":
                        put(("note", "Intent check failed  ·  " + data["reason"].replace("_", " ")))
                    else:
                        put(("note", f"{data['error']}. Check your proxy, model access and API key."))

        async def launch():
            self.loop, self.task = asyncio.get_running_loop(), asyncio.current_task()
            args = cli.options(argv)
            if self.stopping:
                return
            if args.command == "interrupt":
                from .bench import interruption_trials
                result = await interruption_trials(args)
                put(("note", "Passed 3/3. No extra actions after interruption." if not result else "Test failed. Check the logs in runs."))
                return
            load_config()
            args = cli.options(argv)
            key = os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY")
            if not key:
                put(("note", "Gemini API key missing. Check the project .env file."))
                return
            args.feedback = lambda cue: put(("cue", cue))
            args.document = self.document
            args.speech_event = lambda name, value: put((name, value))
            args.animate = self.animate
            await cli.run(args, key, log_factory=PanelLog)

        try:
            asyncio.run(launch())
        except asyncio.CancelledError:
            pass
        except Exception as error:
            while isinstance(error, ExceptionGroup):
                error = error.exceptions[0]
            put(("note", f"{type(error).__name__}. Check audio, display and service settings."))
        finally:
            self.loop = self.task = None
            put(("end", None))

    def stop(self):
        self.end_demo()
        self.mic_on = False
        if self.overlay:
            self.overlay.speech.hide()
            self.overlay.hide()
        if not self.worker or self.stopping:
            return
        self.stopping = True
        self.header("Stopping")
        loop, task = self.loop, self.task
        if loop and task:
            try:
                loop.call_soon_threadsafe(task.cancel)
            except RuntimeError:
                pass

    def destroy(self):
        if self.overlay:
            self.overlay.close()
        self.root.destroy()

    def close(self):
        self.closing = True
        if self.worker:
            self.stop()
        else:
            self.destroy()

    def poll(self):
        refresh = False
        while not self.messages.empty():
            kind, value = self.messages.get_nowait()
            if kind == "end":
                self.mic_on = False
                self.caption, self.action, self.answer, self.level = "", "", "", 0.
                self.worker = None
                if self.closing:
                    self.destroy()
                    return
                if self.overlay:
                    self.overlay.hide()
                    self.overlay.speech.hide()
                self.phase = "Idle"
                self.render()
                self.note("Mic off. Your access selection is unchanged.")
                if self.auto_hidden and self.root.state() == "iconic":
                    self.root.deiconify()
                self.auto_hidden = False
            elif kind in ("level", "partial", "heard", "phase", "issue", "action", "document", "opened_document", "answer"):
                if self.stopping:
                    continue
                if kind in ("document", "opened_document"):
                    self.document = Path(value)
                    self.action = ("Saved  ·  " if kind == "document" else "Document  ·  ") + self.document.name
                    self.note(self.action)
                    self.render()
                elif kind == "answer":
                    self.note(value)
                    self.answer = value
                elif kind == "action":
                    self.action = value
                    self.note(value)
                elif kind == "level":
                    new_level = round(value*24)/24
                    if self.level == new_level:
                        continue
                    self.level = new_level
                elif kind == "phase":
                    if value == "Hearing":
                        self.caption, self.action, self.answer = "", "", ""
                        self.transcript.configure(text="Hearing you…")
                    self.header(value)
                elif kind == "issue":
                    message = RESULTS.get(value, value.replace("_", " ").capitalize())
                    self.action = message
                    self.note(message)
                    if self.overlay and self.overlay.excluded:
                        self.overlay.play(Cue("notice", False, started=clock(), detail=message))
                else:
                    self.caption = value
                    self.transcript.configure(text=" ".join(value.split())[-54:])
                    if kind == "heard":
                        self.note("Heard   " + " ".join(value.split())[:180])
                refresh = True
            elif kind == "cue":
                if value:
                    self.action = value.detail or ACTIONS.get(value.action, value.action)
                    refresh = True
                if self.overlay and self.overlay.excluded and not self.stopping:
                    if value:
                        self.overlay.play(value)
                    else:
                        self.overlay.hide()
                if not value and not self.stopping:
                    self.header("Working")
            elif kind == "clear":
                if self.overlay:
                    self.overlay.hide()
            elif kind == "metric":
                self.timing(value)
            else:
                if kind in ("ready", "listening") and not self.stopping:
                    self.header("Listening")
                    refresh = True
                if kind == "ready" and not self.stopping:
                    self.mic_on = True
                    if (self.overlay and self.overlay.speech.excluded and
                            self.root.focus_displayof() is not None and self.root.state() == "normal"):
                        self.auto_hidden = True
                        self.root.iconify()
                    if self.overlay and self.overlay.excluded:
                        self.overlay.play(Cue("notice", not self.mode, started=clock(), detail=value))
                if value:
                    self.note(value)
        if refresh and self.overlay and self.mic_on and not self.stopping:
            self.overlay.subtitle(self.mode != 0, self.phase, self.caption, self.level,
                                  self.action, self.answer)
        self.root.after(12 if self.worker else 60, self.poll)


def main():
    os.chdir(ROOT)
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.CreateMutexW.restype = wintypes.HANDLE
    mutex = kernel.CreateMutexW(None, False, r"Local\OpenSkidiveVoiceTestPanelPhase12")
    user = ctypes.windll.user32
    if mutex and ctypes.get_last_error() == 183:
        user.FindWindowW.restype = wintypes.HWND
        hwnd = user.FindWindowW(None, TITLE)
        if hwnd:
            user.ShowWindow(wintypes.HWND(hwnd), 9)
            user.SetForegroundWindow(wintypes.HWND(hwnd))
        return
    user.SetProcessDpiAwarenessContext(ctypes.c_void_p(-4))
    root = tk.Tk()
    Panel(root)
    root.mainloop()


if __name__ == "__main__":
    main()
