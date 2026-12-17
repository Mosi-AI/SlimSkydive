"""Local, bounded workflows for explicitly submitted desktop recordings."""
from __future__ import annotations

import asyncio
import tempfile
import time
from contextlib import ExitStack
from pathlib import Path
from urllib.parse import parse_qs, quote_plus, urlsplit

import httpx

from . import board, browser_macos as mac
from .workflow_intent import Workflow

_GAME_HOSTS = {"2048game.com", "www.2048game.com"}
_GOOGLE = {"www.google.com", "google.com"}


def _chrome():
    return mac._focused_window(("com.google.Chrome",))


def _page(target):
    if _chrome() != target:
        raise RuntimeError("Chrome 窗口焦点已改变，已停止")
    area = mac.page(target[1])
    return area, urlsplit(str(mac.attr(area, "URL", "")))


def _matches(url, plan):
    if url.scheme != "https":
        return False
    if plan.kind == "2048":
        return url.hostname in _GAME_HOSTS and url.path in ("", "/")
    return (url.hostname in _GOOGLE and url.path == "/search"
            and parse_qs(url.query).get("q") == [plan.query])


async def _wait(read, timeout=12):
    deadline = time.monotonic() + timeout
    while True:
        value = await asyncio.to_thread(read)
        if value:
            return value
        if time.monotonic() >= deadline:
            raise TimeoutError("未能确认页面或操作结果，已停止")
        await asyncio.sleep(.08)


def _request_web_access(target, stack):
    # Chrome creates its web accessibility tree lazily, even when the toolbar
    # is already visible. Only restore the flag if we enabled it ourselves.
    app = mac.AX.AXUIElementCreateApplication(target[0])
    if not mac.page(target[1]) and not mac.attr(app, "EnhancedUserInterface", True):
        mac.AX.AXUIElementSetAttributeValue(app, "AXEnhancedUserInterface", True)
        stack.callback(mac.AX.AXUIElementSetAttributeValue, app, "AXEnhancedUserInterface", False)


async def _open(plan, stack):
    target = await asyncio.to_thread(_chrome)
    if target:
        _request_web_access(target, stack)
        if "2048" in mac.attr(target[1], "Title", "") and plan.kind == "2048":
            await _wait(lambda: _page(target)[0])
    if target and _matches((await asyncio.to_thread(_page, target))[1], plan):
        return target
    url = ("https://2048game.com/" if plan.kind == "2048" else
           "https://www.google.com/search?q=" + quote_plus(plan.query))
    if not target:
        proc = await asyncio.create_subprocess_exec("/usr/bin/open", "-b", "com.google.Chrome", url)
        if await proc.wait():
            raise RuntimeError("无法启动 Chrome")
        target = await _wait(_chrome)
        _request_web_access(target, stack)
    else:
        pid, win = target
        tabs = await asyncio.to_thread(mac.tab_buttons, win)
        if not tabs:
            raise RuntimeError("无法确认 Chrome 标签页")
        await asyncio.to_thread(mac.key, pid, win, 17, True)

        def new_tab():
            return next((t for t in mac.tab_buttons(win) if t not in tabs and mac.attr(t, "Value")
                         and mac.empty_new_tab(win, t)), None)
        tab = await _wait(new_tab, 3)
        if not mac.attr(tab, "Value") or not mac.empty_new_tab(win, tab):
            raise RuntimeError("新标签页已改变")
        await asyncio.to_thread(mac.navigate, pid, win, url)
    await _wait(lambda: _matches(_page(target)[1], plan))
    return target


def _board(target, plan, container=None):
    area, url = _page(target)
    if not _matches(url, plan):
        raise RuntimeError("已离开 2048 页面")
    if container is None:
        container = next((el for el in mac.walk(area, 24, time.monotonic()+.6)
                          if "tile-container" in mac.attr(el, "DOMClassList", ())), None)
    state = board.read_tiles(mac.attr(x, "DOMClassList", ()) for x in mac.attr(container, "Children", ()))
    return (container, state) if state else None


def _press(target, plan, container, before, direction):
    current = _board(target, plan, container)
    if not current or current[1] != before or mac.address(target[0]) is not None:
        raise RuntimeError("棋盘或输入焦点已改变")
    mac.key(*target, board.KEYS[direction])


async def _play(target, plan, step):
    container, state = await _wait(lambda: _board(target, plan))
    for i in range(plan.count):
        direction, expected = board.choose(state)
        async with step(f"2048 {i+1}/{plan.count} {direction}"):
            await asyncio.to_thread(_press, target, plan, container, state, direction)
            await asyncio.sleep(.22)
            def confirmed():
                pair = _board(target, plan, container)
                return pair[1] if pair and board.spawned(expected, pair[1]) else None
            state = await _wait(confirmed, 2)
    return f"2048 已完成 {plan.count} 步，最大方块 {max(state)}"


def _results(target, plan):
    area, page_url = _page(target)
    if not _matches(page_url, plan):
        return None  # Chrome can briefly replace its web area during navigation.
    rows = []
    seen = set()
    deadline = time.monotonic() + 2
    for el in mac.attr(area, "LinkUIElements") or mac.walk(area, 32, deadline):
        if mac.attr(el, "Role") != "AXLink":
            continue
        heading = next((x for x in mac.attr(el, "Children", ()) if mac.attr(x,"Role") == "AXHeading"), None)
        if heading is None:
            continue
        href = str(mac.attr(el, "URL", ""))
        url = urlsplit(href)
        if url.scheme not in ("https","http") or not url.hostname or url.username or href in seen:
            continue
        if url.hostname in _GOOGLE and url.path in ("/search","/aclk","/pagead/aclk"):
            continue
        title = mac.attr(heading, "Title") or mac.attr(heading, "Description") or mac.attr(el, "Title")
        title = " ".join(str(title or url.hostname).split())[:180]
        if url.hostname in _GOOGLE and url.path == "/goto":
            # Preserve the visible site name if Google only offers an opaque link.
            title = " ".join(str(mac.attr(el, "Title") or title).split())[:180]
        rows.append((title, href))
        seen.add(href)
        if len(rows) == plan.count:
            return rows


async def _destinations(rows):
    """Read only Google redirect headers. Never fetch the destination or run scripts."""
    from urllib.request import getproxies_macosx_sysconf
    proxy = getproxies_macosx_sysconf().get("https")
    async with httpx.AsyncClient(proxy=proxy, trust_env=False, timeout=2, follow_redirects=False) as client:
        async def resolve(title, link):
            url = urlsplit(link)
            if url.netloc not in _GOOGLE or url.scheme != "https" or url.path not in ("/goto", "/url"):
                return title, link
            try:
                async with client.stream("GET", link) as reply:
                    location = reply.headers.get("location", "")
                    dest = urlsplit(location)
                    if (reply.is_redirect and dest.scheme in ("https", "http") and dest.hostname
                            and dest.hostname not in _GOOGLE and not dest.username):
                        return title.split(" https://")[0], location
            except (httpx.HTTPError, ValueError):
                pass
            return title + " [Google 跳转]", link
        return await asyncio.gather(*(resolve(*row) for row in rows))


def _write(folder, query, rows):
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=folder, prefix="Google-", suffix=".txt",
                                     mode="w", encoding="utf-8", delete=False) as f:
        f.write(f"Google · {query}\n\n")
        for i, (title, url) in enumerate(rows, 1):
            f.write(f"{i}. {title}\n   {url}\n\n")
        return Path(f.name)


async def _show(path):
    proc = await asyncio.create_subprocess_exec("/usr/bin/open", "-b", "com.microsoft.VSCode", str(path))
    if await proc.wait():
        raise RuntimeError(f"无法打开 VS Code，文件已保存到 {path}")

    def visible():
        for app in mac.AppKit.NSRunningApplication.runningApplicationsWithBundleIdentifier_("com.microsoft.VSCode"):
            root = mac.AX.AXUIElementCreateApplication(app.processIdentifier())
            if any(path.name in mac.attr(w, "Title", "") for w in mac.attr(root, "Windows", ())):
                return True
        return False

    try:
        await _wait(visible, 10)
    except TimeoutError:
        raise RuntimeError(f"文档已保存，未能确认 VS Code 窗口标题：{path}") from None


async def run(plan: Workflow, step, *, folder=None, show=_show):
    with ExitStack() as stack:
        async with step("Chrome · 2048" if plan.kind == "2048" else f"Google · {plan.query}"):
            target = await _open(plan, stack)
        if plan.kind == "2048":
            return await _play(target, plan, step)
        async with step(f"读取前 {plan.count} 个搜索结果"):
            rows = await _wait(lambda: _results(target, plan))
            rows = await _destinations(rows)
        async with step("保存并打开 VS Code 文档"):
            if not _matches((await asyncio.to_thread(_page, target))[1], plan):
                raise RuntimeError("搜索页面已改变")
            path = _write(folder or Path.home() / "SlimSkydive" / "Exports", plan.query, rows)
            await show(path)
        return f"已保存 {len(rows)} 个结果到 {path}"
