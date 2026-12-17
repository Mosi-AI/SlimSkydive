"""Focused Safari/Chrome actions and named app shortcuts. Never type into an unverified field or use the clipboard."""
from __future__ import annotations

import re
import time
from urllib.parse import parse_qs, urlsplit

import AppKit
import ApplicationServices as AX
import Quartz as Q

from .browser_intent import browser_request
from .esc_monitor import SYNTHETIC_EVENT_TAG


def attr(obj, key, default=None):
    if obj is None:
        return default
    err, value = AX.AXUIElementCopyAttributeValue(obj, "AX" + key, None)
    return value if not err else default


def walk(obj, depth, deadline, *, reverse=False):
    if depth < 0 or time.monotonic() >= deadline:
        return
    yield obj
    children = attr(obj, "Children", ())
    for child in reversed(children) if reverse else children:
        if time.monotonic() >= deadline:
            return
        yield from walk(child, depth - 1, deadline, reverse=reverse)


def page(window):
    return next((e for e in walk(window, 12, time.monotonic()+.4) if attr(e,"Role") == "AXWebArea"), None)


def result_link(area, index):
    url = urlsplit(str(attr(area, "URL", "")))
    if url.hostname not in ("www.google.com", "google.com") or url.path != "/search":
        return None
    deadline = time.monotonic() + .55
    links = attr(area, "LinkUIElements") or (
        x for x in walk(area, 30, deadline) if attr(x,"Role") == "AXLink"
    )
    for el in links:
        if time.monotonic() > deadline:
            break
        if not any(attr(c,"Role") == "AXHeading" for c in attr(el, "Children", ())):
            continue
        target = urlsplit(str(attr(el, "URL", "")))
        if target.scheme != "https" or target.path in ("/aclk", "/search"):
            continue
        if index == 0:
            return el
        index -= 1
    return None


def system_focus():
    return attr(AX.AXUIElementCreateSystemWide(), "FocusedApplication")


def visible_browser():
    """Chrome may expose AXFrontmost on its process but no system-wide AX focus."""
    windows = Q.CGWindowListCopyWindowInfo(
        Q.kCGWindowListOptionOnScreenOnly | Q.kCGWindowListExcludeDesktopElements,
        Q.kCGNullWindowID,
    )
    for w in windows:
        if w.get(Q.kCGWindowLayer) != 0 or w.get(Q.kCGWindowAlpha, 0) <= 0:
            continue
        pid = w[Q.kCGWindowOwnerPID]
        app = AppKit.NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
        if not app or app.bundleIdentifier() not in ("com.google.Chrome", "com.apple.Safari"):
            return None
        root = AX.AXUIElementCreateApplication(pid)
        return root if attr(root, "Frontmost") else None
    return None


def focused_browser():
    return _focused_window(("com.apple.Safari", "com.google.Chrome"))


def _focused_window(bundles):
    focused = system_focus()
    if focused is None:
        focused = visible_browser()
    if focused is None:
        return None
    err, pid = AX.AXUIElementGetPid(focused, None)
    if err:
        return None
    app = AppKit.NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
    if not app or app.bundleIdentifier() not in bundles:
        return None
    win = attr(focused, "FocusedWindow")
    if attr(win, "Subrole") != "AXStandardWindow":
        return None
    return pid, win


def key(pid, window, code, command=False, text=None):
    if focused_browser() != (pid, window):
        raise RuntimeError("Browser focus changed")
    _post_key(pid, code, command, text)


def quit_frontmost(name, bundle):
    """Send one quit request to the verified process. Never force quit."""
    target = _focused_window((bundle,))
    if not target:
        raise RuntimeError(f"请先将 {name} 的主窗口切到前台")
    pid, window = target
    if attr(window, "Sheets", ()) or attr(window, "Modal", False):
        raise RuntimeError(f"请先处理 {name} 的对话框")
    if _focused_window((bundle,)) != target:
        raise RuntimeError("前台窗口已切换，已取消退出")
    if bundle == "com.google.Chrome":
        # Chrome can ignore synthetic Cmd+Q. Use one normal quit request,
        # leaving any download or confirmation dialogs to the user.
        _request_chrome_quit(pid)
    else:
        _post_key(pid, 12, command=True)


def _request_chrome_quit(pid):
    app = AppKit.NSRunningApplication.runningApplicationWithProcessIdentifier_(pid)
    if not app or app.bundleIdentifier() != "com.google.Chrome" or not app.terminate():
        raise RuntimeError("Chrome 未接受退出请求")


def _post_key(pid, code, command=False, text=None):
    def post(code, down, flags=0, text=None):
        event = Q.CGEventCreateKeyboardEvent(None, code, down)
        if text:
            Q.CGEventKeyboardSetUnicodeString(event, len(text), text)
        Q.CGEventSetFlags(event, flags)
        Q.CGEventSetIntegerValueField(event, Q.kCGEventSourceUserData, SYNTHETIC_EVENT_TAG)
        Q.CGEventPostToPid(pid, event)
    flags = Q.kCGEventFlagMaskCommand if command else 0
    if command:
        post(55, True, flags)
    try:
        post(code, True, flags, text)
        post(code, False, flags, text)
    finally:
        if command:
            post(55, False)


def address(pid):
    field = attr(AX.AXUIElementCreateApplication(pid), "FocusedUIElement")
    if attr(field, "Role") not in ("AXTextField","AXComboBox"):
        return None
    if (attr(field,"Identifier") == "WEB_BROWSER_ADDRESS_AND_SEARCH_FIELD" or
            attr(field,"Description") in ("地址和搜索栏","Address and search bar")):
        parent = attr(field, "Parent")
        for _ in range(10):
            role = attr(parent,"Role")
            if role == "AXToolbar":
                return field
            if role in (None, "AXWebArea"):
                return None
            parent = attr(parent, "Parent")
    return None


def navigate(pid, window, url):
    for _ in range(2):
        key(pid,window,37,command=True)
        deadline = time.monotonic() + .25
        while time.monotonic() < deadline:
            if address(pid) is not None:
                break
            time.sleep(.01)
        if address(pid) is not None:
            break
    field = address(pid)
    if not field:
        raise RuntimeError("Browser address bar unavailable")
    key(pid,window,0,text=url)
    deadline = time.monotonic()+.4
    while time.monotonic() < deadline:
        if attr(field,"Value") == url and address(pid) == field:
            key(pid,window,36)
            return
        time.sleep(.01)
    raise RuntimeError("Could not confirm search address")


def tab_buttons(window):
    """Exclude in-page tab groups and translation popovers."""
    deadline = time.monotonic() + .25
    todo = [window]
    while todo and time.monotonic() < deadline:
        node = todo.pop(0)
        role = attr(node, "Role")
        if role == "AXWebArea":
            continue
        if role == "AXTabGroup":
            tabs = [e for e in attr(node, "Children", ()) if attr(e,"Subrole") == "AXTabButton"]
            if tabs:
                return tabs
        todo.extend(attr(node, "Children", ()))
    return []


def empty_new_tab(window, tab):
    """Only allow the last tab to close on a blank Chrome new-tab screen."""
    # Chrome appends memory use to the accessible title of a revisited tab.
    title = re.sub(r" - (?:内存用量|Memory usage) - [0-9.,]+ [KMG]B$", "",
                   attr(tab, "Title", ""), flags=re.I)
    if title not in ("新标签页", "新的标签页", "新的无痕式标签页", "New Tab", "New Incognito Tab"):
        return False
    deadline = time.monotonic() + .08
    todo = [window]
    while todo and time.monotonic() < deadline:
        node = todo.pop(0)
        role = attr(node, "Role")
        if role == "AXWebArea":
            continue
        if role == "AXToolbar":
            for field in walk(node, 6, deadline):
                if (attr(field, "Role") in ("AXTextField", "AXComboBox")
                        and attr(field, "Description") in ("地址和搜索栏", "Address and search bar")):
                    return attr(field, "Value") == ""
        else:
            todo.extend(attr(node, "Children", ()))
    return False


def selected_tab(window):
    tabs = tab_buttons(window)
    selected = [t for t in tabs if attr(t, "Value")]
    if len(selected) == 1 and (len(tabs) > 1 or empty_new_tab(window, selected[0])):
        return selected[0]


def venue_link(area, value):
    """Search the alphabetized OpenReview directory, verifying the actual heading and URL."""
    deadline = time.monotonic() + .16
    todo = [area]
    while todo and time.monotonic() < deadline:
        node = todo.pop(0)
        children = attr(node, "Children", ())
        if attr(node, "DOMIdentifier") == "all-venues":
            break
        if len(children) <= 32:
            todo.extend(children)
    else:
        return None
    entries = next((attr(child, "Children", ()) for child in children
                    if attr(child, "Role") == "AXList"), ())

    def entry(i):
        link = entries[i]
        for _ in range(4):
            if attr(link, "Role") == "AXLink":
                return str(attr(link, "Title", "")).upper(), link
            children = attr(link, "Children", ())
            if not children:
                break
            link = children[0]
        return "", None

    low, high = 0, len(entries)
    while low < high and time.monotonic() < deadline:
        mid = (low + high) // 2
        title, _ = entry(mid)
        if title < value:
            low = mid + 1
        else:
            high = mid
    for i in range(low, min(low + 6, len(entries))):
        title, link = entry(i)
        if title != value:
            break
        url = urlsplit(str(attr(link, "URL", "")))
        if (url.scheme == "https" and url.hostname == "openreview.net" and url.path == "/group"
                and parse_qs(url.query).get("id") == ["thecvf.com/" + value]):
            return link
    return None


def find_target(window, kind, value):
    area = page(window)
    if area is None:
        return None
    if kind == "result":
        return result_link(area, int(value))
    source = urlsplit(str(attr(area, "URL", "")))
    if source.scheme not in ("http", "https"):
        return None
    venue = kind == "venue" and source.hostname == "openreview.net"
    if venue and value in ("CVPR", "ICCV"):
        quick = venue_link(area, value)
        if quick is not None:
            return quick
    # Footer links come after hundreds of venues. Verify the canonical
    # destination before accepting a match without scanning for duplicates.
    if kind == "link" and source.hostname == "openreview.net" and value == "aboutopenreview":
        for el in walk(area, 20, time.monotonic() + .12, reverse=True):
            if (attr(el, "Role") == "AXLink" and attr(el, "Title") == "About OpenReview"
                    and str(attr(el, "URL")) == "https://openreview.net/about"):
                return el
    deadline = time.monotonic() + (1.0 if venue else .48)
    links = attr(area, "LinkUIElements") or (
        e for e in walk(area, 32, deadline) if attr(e, "Role") == "AXLink"
    )
    matches = {}
    for link in links:
        if time.monotonic() > deadline:
            return None
        title = attr(link, "Title") or attr(link, "Description") or ""
        if "".join(title.casefold().split()) != "".join(value.casefold().split()):
            continue
        url = urlsplit(str(attr(link, "URL", "")))
        if url.scheme != "https" or not url.hostname:
            continue
        if venue:
            if url.hostname != "openreview.net" or url.path != "/group":
                continue
            if value in ("CVPR", "ICCV"):
                if parse_qs(url.query).get("id") == ["thecvf.com/"+value]:
                    return link
                continue
        matches[url.geturl()] = link
        if len(matches) > 1:
            return None
    return next(iter(matches.values())) if len(matches) == 1 and time.monotonic() < deadline else None


def execute(text, pid, window=None, element=None):
    target = focused_browser()
    if not target or target[0] != pid or (window is not None and target[1] != window):
        raise RuntimeError("Browser focus changed")
    _, window = target
    kind, value = browser_request(text) or ("", "")
    if kind in ("google", "bilibili", "openreview"):
        navigate(pid, window, value or "https://openreview.net/")
        return
    if kind in ("result", "venue", "link"):
        if element is not None and focused_browser() == target and not AX.AXUIElementPerformAction(element, "AXPress"):
            return
        raise RuntimeError("Link no longer available")
    if kind == "close":
        if element is None or selected_tab(window) != element:
            raise RuntimeError("Cannot verify selection or last tab is not blank")
        key(pid, window, 13, command=True)
        return
    if kind in ("first", "last", "next", "prev") or kind.startswith("tab"):
        tabs = tab_buttons(window)
        if not tabs:
            raise RuntimeError("Cannot identify browser tabs")
        if kind in ("next", "prev"):
            idx = next(i for i,t in enumerate(tabs) if attr(t,"Value"))
            idx = (idx + (1 if kind == "next" else -1)) % len(tabs)
        else:
            idx = 0 if kind == "first" else -1 if kind == "last" else int(kind[3:])-1
        if idx >= len(tabs) or focused_browser() != target or AX.AXUIElementPerformAction(tabs[idx], "AXPress"):
            raise RuntimeError("Tab unavailable")
        return
    shortcuts = {"back":33, "forward":30, "reload":15, "new":17}
    if kind in shortcuts:
        key(pid, window, shortcuts[kind], command=True)
        return
    if kind in ("pageup","pagedown","home","end"):
        # Avoid walking a large page just to send Page Up or Page Down.
        title = attr(window, "Title", "")
        area = page(window) if not title or "2048" in title else None
        url = urlsplit(str(attr(area, "URL", "")))
        if url.hostname in ("2048game.com","www.2048game.com","play2048.co","www.play2048.co") and kind in ("pageup","pagedown"):
            key(pid, window, 126 if kind == "pageup" else 125)
        else:
            key(pid, window, {"pageup":116,"pagedown":121,"home":115,"end":119}[kind])
        return
    raise RuntimeError("Unknown browser request")
