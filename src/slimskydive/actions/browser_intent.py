"""Parse standalone browser requests. Unclear or compound goals stay with vision."""
from __future__ import annotations

from dataclasses import dataclass, field
import re
from urllib.parse import quote_plus

from ..types import ActionCommand

_ENGINES = {
    "google": "https://www.google.com/search?q=",
    "bilibili": "https://search.bilibili.com/all?keyword=",
}
_COMPOUND = re.compile(
    r"[，,。！？?;；\n]|然后|接着|再(?:打开|点击|搜索|关闭)|并(?:且|打开|点击|关闭)|不要|取消|"
    r"\b(?:then|and (?:open|click|close|search)|instead)\b", re.I
)


def _clean(text: str) -> str:
    return re.sub(r"^(?:请(?:帮我)?|帮我|please\s+)\s*", "", text.strip().rstrip("。.!！"), flags=re.I).strip()


def search_url(text: str) -> str | None:
    goal = _clean(text)
    match = re.fullmatch(
        r"(?:(?:在|用|通过)?\s*(谷歌|google|chrome|B站|哔哩哔哩|bilibili)\s*(?:浏览器)?(?:里|中)?)?"
        r"\s*(?:搜索一下|搜索|搜一下|搜一搜|查找|搜)\s*(.+)", goal, re.I,
    ) or re.fullmatch(r"search (?:(Google|Bilibili) )?for (.+)", goal, re.I)
    if not match:
        return None
    query = match[2].strip()
    if (not query or len(query) > 120 or _COMPOUND.search(query)
            or query in ("索", "一下", "结果", "框", "按钮", "栏", "一搜")):
        return None
    engine = "bilibili" if (match[1] or "").lower() in ("b站","哔哩哔哩","bilibili") else "google"
    return _ENGINES[engine] + quote_plus(query)


def result_index(text: str) -> int | None:
    goal = _clean(text).lower()
    match = re.fullmatch(r"(?:打开|点击|点开|点一下|点)?第([一二三四五1-5])(?:条|个)(?:(?:搜索)?结果|网站|链接|网页)", goal.replace(" ",""))
    if match:
        return "一二三四五12345".index(match[1]) % 5
    match = re.fullmatch(r"(?:open|click)(?: on)? the (first|second|third) search result", goal)
    return ["first", "second", "third"].index(match[1]) if match else None


_PATTERNS = {
    "back": r"(?:网页|点击|点)?(?:回退|后退|返回)(?:上一页|上一个页面)?|(?:回到|退回)(?:上一页|上一个页面)|go back(?: one page)?",
    "forward": r"(?:点击|点)?前进(?:一页|到下一页)?|go forward(?: one page)?",
    "reload": r"刷新(?:一下)?(?:当前)?(?:页面|网页)?|重新加载(?:页面)?|reload(?: the page)?|refresh(?: the page)?",
    # Only tolerate tab homophones in standalone creation requests.
    "new": (
        r"(?:浏览器)?(?:新建(?:一个|个)?新?(?:页面|网页|标签[页液也])"
        r"|(?:打开|开)(?:一个|个)?(?:新(?:页面|网页|标签[页液也])|标签页))"
        r"|(?:open (?:a )?)?new tab"
    ),
    "close": r"(?:关闭|关掉)(?:(?:当前|这个)(?:页|标签)|(?:当前|这个)?(?:页面|网页|标签页))|close (?:(?:the current|this) )?tab",
    "next": r"(?:切换到|切到|点击)?下一个标签页|next tab",
    "prev": r"(?:切换到|切到|点击)?上一个标签[页也]|previous tab",
    "home": r"(?:回到|返回|滑到|滚到|滚动到)(?:页面)?(?:顶部|最上面|页首)|scroll to (?:the )?top",
    "end": r"(?:去|滑到|花到|滚到|滚动到)(?:页面)?(?:最?底部|最下面|页尾)|scroll to (?:the )?bottom",
    "openreview": r"(?:打开|访问|进入|open )open\s*review(?:\.net)?(?:首页|网站)?",
}


def browser_request(text: str) -> tuple[str, str] | None:
    goal = _clean(text).lower()
    if not goal or _COMPOUND.search(goal):
        return None
    if url := search_url(text):
        return ("google" if url.startswith(_ENGINES["google"]) else "bilibili", url)
    index = result_index(text)
    if index is not None:
        return "result", str(index)
    compact = goal.replace(" ", "") if re.search("[一-鿿]", goal) else goal
    for kind, pattern in _PATTERNS.items():
        if re.fullmatch(pattern, compact):
            return kind, ""
    scroll = re.fullmatch(r"(?:页面)?(?:向|往)?([上下])(?:滑动|滑|滚动|滚|翻)(?:一下|一页|一点)?", compact)
    if scroll:
        return ("pageup" if scroll[1]=="上" else "pagedown"), ""
    tab = re.fullmatch(r"(?:点击|点开|打开|点一下|切换到|切到|选择)?(最左边?|最右边?|最后一个|第[一二三四五六七八1-8]个)的?标签(?:页)?", compact)
    if tab:
        pos = tab[1]
        if pos.startswith("最"):
            return ("first" if "左" in pos else "last"), ""
        n = "一二三四五六七八12345678".index(pos[1]) % 8 + 1
        return ("first" if n==1 else f"tab{n}"), ""
    link = re.fullmatch(r"(?:点击|点开|点一下|打开|click (?:on )?)\s*(.{1,48})", goal)
    if link:
        label = link[1].strip()
        if re.search(r"删除|付款|支付|下单|购买|抢购|提交|确认|发送|下载|退出|登录|标签页|\b(?:pay|buy|delete|submit|send|download|checkout|confirm)\b",label):
            return None
        acronym = label.replace(" ", "").upper()
        if acronym in {"CVPR", "ICCV", "ICLR", "ICML", "NEURIPS", "ECCV", "AAAI"}:
            return "venue", acronym
        if len(label) >= 2 and not goal.startswith("打开"):
            return "link", "".join(label.split())
    return None


def is_page_back(text: str) -> bool:
    return browser_request(text) == ("back", "")


@dataclass(frozen=True)
class BrowserCommand(ActionCommand):
    # Native references stay out of JSON args and persisted history.
    window: object = field(default=None, repr=False, compare=False)
    element: object = field(default=None, repr=False, compare=False)


def match_browser_action(text: str):
    import sys
    if sys.platform != "darwin" or not (request := browser_request(text)):
        return None
    from . import browser_macos as mac
    kind, value = request
    target = mac.focused_browser()
    if not target:
        if kind == "close":
            # Never ask vision to guess a close target after a failed focus check.
            return BrowserCommand("browser", {"text": text, "pid": None}, f"browser {text}")
        print(f"[Browser] {kind}: no verified foreground browser", flush=True)
        return None
    pid, window = target
    element = None
    if kind in ("link", "venue", "result"):
        element = mac.find_target(window, kind, value)
        if element is None:
            return None
    if kind == "close":
        element = mac.selected_tab(window)
    return BrowserCommand("browser", {"text": text, "pid": pid}, f"browser {text}",
                          window=window, element=element)
