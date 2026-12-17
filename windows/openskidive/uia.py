"""Read-only native UIA discovery and pattern invocation in the bound foreground window."""
import asyncio
from collections import Counter

from . import browser, winapps, native_windows
from .apps import normalize
from .desktop_actions import Target, Snapshot, safe_label
from .metrics import clock
from .windows import foreground, escape_down

# Limit discovery to actionable native controls. Do not mine document text or field values.
ROLES = ("Button", "MenuItem", "TabItem", "ListItem", "TreeItem", "ComboBox",
         "CheckBox", "RadioButton", "Edit", "SplitButton")
PATTERNS = {"invoke_element": ("Invoke", "Invoke"),
            "select_element": ("SelectionItem", "Select"),
            "expand_element": ("ExpandCollapse", "Expand"),
            "collapse_element": ("ExpandCollapse", "Collapse"),
            "toggle_element": ("Toggle", "Toggle"),
            "set_value": ("Value", "SetValue")}


def _pattern(m, el, op):
    name = PATTERNS[op][0]
    pat = el.GetCurrentPattern(getattr(m, "UIA_" + name + "PatternId"))
    if pat:
        return pat.QueryInterface(getattr(m, "IUIAutomation" + name + "Pattern"))


def _state(m, el, op):
    if op in ("toggle_element", "select_element", "expand_element", "collapse_element"):
        pattern = _pattern(m, el, op)
        if not pattern:
            raise ValueError("unsupported_control")
        if op == "select_element":
            return "selected" if pattern.CurrentIsSelected else "unselected"
        if op == "toggle_element":
            return str(pattern.CurrentToggleState)
        return str(pattern.CurrentExpandCollapseState)
    return ""


def _native_window(wdw):
    winapps.check_window(wdw)
    h = wdw.hwnd
    if foreground() != h or escape_down():
        raise ValueError("lost_focus")
    if (winapps.browser_window(h) or native_windows.modal(h) or
            winapps.application_name(h).lower() in
            ("cmd", "powershell", "pwsh", "windowsterminal", "conhost", "mintty", "consent", "logonui")):
        raise ValueError("unsupported_control")


def _belongs(m, api, el, root):
    for _ in range(32):
        el = api.RawViewWalker.GetParentElement(el)
        if not el:
            return False
        if api.CompareElements(el, root):
            return True
        if el.CurrentControlType in (m.UIA_DocumentControlTypeId, m.UIA_TitleBarControlTypeId,
                                     m.UIA_WindowControlTypeId):
            return False
    return False


def _shortlist(rows, intent):
    """Keep ambiguous duplicates out of model-visible lists, even at the cutoff."""
    if intent.operation != "inspect" or len(rows) <= 24:
        return rows
    keys = Counter((role, normalize(name)) for role, name, _ in rows)
    unique = [r for r in rows if keys[r[0], normalize(r[1])] == 1]
    def priority(row):
        role, name, _ = row
        if intent.query and normalize(name) == normalize(intent.query):
            return 0
        if role in ("MenuItem", "TabItem", "RadioButton", "ComboBox", "SplitButton"):
            return 1
        return 3 if name.isnumeric() else 2
    return sorted(unique, key=priority)[:24]


def _controls(m, api, wdw, intent, context=None):
    _native_window(wdw)
    root = api.ElementFromHandle(wdw.hwnd)
    roles = {getattr(m, "UIA_" + role + "ControlTypeId"): role for role in ROLES}
    cond = None
    for role in roles:
        test = api.CreatePropertyCondition(m.UIA_ControlTypePropertyId, role)
        cond = test if cond is None else api.CreateOrCondition(cond, test)
    cache = api.CreateCacheRequest()
    for prop in (m.UIA_NamePropertyId, m.UIA_ControlTypePropertyId, m.UIA_IsEnabledPropertyId,
                 m.UIA_IsOffscreenPropertyId, m.UIA_IsPasswordPropertyId):
        cache.AddProperty(prop)
    items = root.FindAllBuildCache(m.TreeScope_Descendants, cond, cache)
    if items.Length > 1200:
        raise ValueError("ambiguous_target")
    wanted = normalize(intent.query)
    matches = []
    rows = []
    for i in range(items.Length):
        el = items.GetElement(i)
        if not el.CachedIsEnabled or el.CachedIsOffscreen or el.CachedIsPassword:
            continue
        name = (el.CachedName or "").strip()
        role = roles.get(el.CachedControlType)
        if not role or not safe_label(name):
            continue
        if context is not None and role in ("MenuItem", "TabItem", "TreeItem", "RadioButton", "CheckBox"):
            context.add((role, name))
        if wanted:
            label = normalize(name)
            if intent.operation == "match":
                if min(len(wanted), len(label)) < 2 or not (wanted in label or label in wanted):
                    continue
            elif (wanted not in label if intent.operation == "inspect" else wanted != label):
                continue
        if role == "Edit" and intent.operation != "set_value":
            continue
        rows.append((role, name, el))
    for role, name, el in _shortlist(rows, intent):
        if not _belongs(m, api, el, root):
            continue
        if intent.operation in ("inspect", "match"):
            available = ("invoke_element", "select_element", "expand_element", "collapse_element")
        elif intent.operation == "invoke_element":
            available = ("invoke_element", "select_element", "expand_element", "toggle_element")
        else:
            available = (intent.operation,)
        ops = tuple(op for op in available if (op != "set_value" or role == "Edit")
                    and _pattern(m, el, op))
        if not ops:
            if intent.operation not in ("inspect", "match"):
                raise ValueError("unsupported_control")
            continue
        rid = tuple(el.GetRuntimeId())
        if not rid:
            continue
        matches.append((Target(wdw, name, ops, role, rid, _state(m, el, ops[0])), el))
        if len(matches) > 24:
            raise ValueError("ambiguous_target")
    return matches


def snapshot(source, serial, intent, catalog):
    if foreground() != source or escape_down():
        raise ValueError("lost_focus")
    windows = winapps.list_windows()
    context = set()
    if intent.window:
        targets = native_windows.window_targets(windows, source, intent, catalog)
    else:
        wdw = next((w for w in windows if w.hwnd == source), None)
        if not wdw:
            raise ValueError("window_missing")
        with browser._automation() as (m, api):
            targets = tuple(t for t, _ in _controls(m, api, wdw, intent, context))
            if not targets and intent.operation == "invoke_element":
                # Only expose related safe labels, never fall back to a blind click.
                from .desktop_actions import Intent
                intent = Intent("match", intent.query)
                targets = tuple(t for t, _ in _controls(m, api, wdw, intent))
    if foreground() != source or escape_down():
        raise ValueError("lost_focus")
    return Snapshot(intent, source, serial, targets, tuple(sorted(context)))


def _act(turn, snapshot, target, op, enabled, current):
    with browser._automation() as (m, api):
        context = set()
        controls = _controls(m, api, target.window, snapshot.intent, context)
        if snapshot.context != tuple(sorted(context)):
            raise ValueError("target_changed")
        matches = [(t, el) for t, el in controls if t.label == target.label and t.role == target.role]
        if len(matches) != 1 or matches[0][0] != target:
            raise ValueError("target_changed")
        _, el = matches[0]
        pattern = _pattern(m, el, op)
        if (not pattern or not el.CurrentIsEnabled or el.CurrentIsPassword or el.CurrentIsOffscreen
                or (el.CurrentName or "").strip() != target.label):
            raise ValueError("target_changed")
        if op == "set_value" and (pattern.CurrentIsReadOnly or pattern.CurrentValue != ""):
            raise ValueError("unsafe_field")
        before = _state(m, el, op)
        if not current() or escape_down():
            return "interrupted"
        if not enabled:
            return "preview"
        if (op, before) in (("select_element", "selected"), ("expand_element", "1"), ("collapse_element", "0")):
            return "verified"
        _native_window(target.window)
        args = (snapshot.intent.value,) if op == "set_value" else ()
        if not current():
            return "interrupted"
        turn.dispatch = turn.dispatch or clock()
        turn.steps += 1
        getattr(pattern, PATTERNS[op][1])(*args)
        if op == "invoke_element":
            # Invoke has no completion receipt. Re-observe rather than replay.
            return "dispatched"
        if not current():
            return "unverified_step"
        if op == "set_value":
            return "verified" if pattern.CurrentValue == args[0] else "unverified_step"
        after = _state(m, el, op)
        if op == "toggle_element":
            return "verified" if before != after else "unverified_step"
        expected = {"select_element": "selected", "expand_element": "1", "collapse_element": "0"}
        return "verified" if after == expected[op] else "unverified_step"


async def execute(turn, snapshot, name, args, enabled, current, alive):
    target = snapshot.bind(name, args)
    if snapshot.intent.window:
        return await native_windows.execute(turn, target, args["operation"], enabled, current, alive)
    # A provider may block in Invoke while showing a modal dialog. Never resend on timeout.
    active = True
    try:
        async with asyncio.timeout(3):
            return await asyncio.to_thread(_act, turn, snapshot, target, name, enabled,
                                           lambda: active and current())
    except TimeoutError:
        return "unverified_step"
    finally:
        active = False
