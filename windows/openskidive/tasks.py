"""Ground model choices in this utterance. No model-supplied paths or shell commands."""
import re
from urllib.parse import urlsplit

from .apps import BROWSER_NAMES, normalize
from . import search


SITES = {"2048": "play2048.co", "二零四八": "play2048.co", "二〇四八": "play2048.co",
         "两千零四十八": "play2048.co", "github": "github.com", "百度": "www.baidu.com",
         "openreview": "openreview.net"}
SITES.update({alias: urlsplit(search.PROVIDERS[key].endpoint).hostname
              for alias, key in search.ALIASES.items() if not search.PROVIDERS[key].site})
HOST = re.compile(r"(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,24}", re.I | re.ASCII)
OPEN = re.compile(r"(?:(?:请)?(?:帮我|给我)?(?:打开|进入|访问|前往|去)(?:网站|网页)?\s*|"
                  r"(?:open|visit|go to|navigate to) (?:the )?)(.+)", re.I)
DESTINATION = re.compile(
    r"(?:(?:请)?(?:帮我|给我|我想要?|我要)?(?:打开|进入|访问|前往)|我想(?:看一看|看看)|"
    r"(?:(?:i want to|i['’]d like to|please)\s+)?(?:open|visit|go to)\s+(?:the )?)"
    r"\s*(.+)", re.I)
SEARCH_WEB = re.compile(r"(?:(?:请)?(?:帮我|给我)?(?:打开浏览器\s*(?:并|再)?|在浏览器里?|在网上|上网|网页)?"
                        r"(?:搜索|搜一下|搜一搜)\s*|(?:web search|search(?: the web)?(?: for)?) )(.+)", re.I)
TYPE = re.compile(r"(?:(?:请)?(?:帮我)?输入(?:文字|文本)?\s*|type )(.+)", re.I)
COMPOUND = re.compile(r"[,，。;；]|然后|并且|并(?:打开|进入|找|搜|点|玩|输入)|"
                      r"(?:浏览器|chrome|edge)(?:里|中|去|打开|找|搜|访问)|\b(?:and|then)\b", re.I)
TASK = re.compile(r"^(?:执行任务|完成任务|任务模式|访问|前往|尝试|试着|操作|浏览|"
                  r"(?:task|use|browse)\b)", re.I)
EXPLICIT = re.compile(r"^(?:(?:请)?(?:帮我)?(?:执行任务|任务模式)|task\b)[\s:，,]*(?=\S)", re.I)
PASSIVE = re.compile(r"^(?:(?:请)?(?:帮我|给我|替我)?(?:复制|拷贝|保存|总结|解释|告诉|怎么|如何|读|看一下)|"
                     r"(?:what|which|how|where|why|tell|explain|read|look|copy|save|summari[zs]e)\b)", re.I)
GAME_INPUT = re.compile(r"玩|游戏|方向键|箭头|按键|\b(?:play|game|arrow|arrows)\b", re.I)
SENSITIVE = re.compile(r"密码|验证码|口令|密钥|银行卡|助记词|password|passcode|secret|api.?key|"
                       r"token\b|credit.?card|one.time.code", re.I)


def website(value):
    """Direct navigation accepts a public-looking HTTPS hostname and optional simple path."""
    if not isinstance(value, str) or not re.fullmatch(
            r"(?:https://)?[a-z0-9.-]+(?:/[\w./~-]*)?", value, re.I | re.ASCII):
        raise ValueError("invalid_site")
    parsed = urlsplit(value if "://" in value else "https://" + value)
    host = parsed.hostname
    if (not host or not HOST.fullmatch(host) or len(host) > 253
            or host.endswith((".local", ".internal", ".localhost", ".lan", ".home", ".onion"))
            or ".." in parsed.path):
        raise ValueError("invalid_site")
    return "https://" + host + (parsed.path or "/")


def literal(value):
    if (not isinstance(value, str) or not 1 <= len(value.strip()) <= 160
            or not value.isprintable() or SENSITIVE.search(value)):
        raise ValueError("invalid_arguments")
    return value.strip()


def destination(text):
    """Keep the original name in a single navigation request, independent of the model."""
    m = DESTINATION.fullmatch(text.strip(" \t。,.，!！?？"))
    if not m:
        return ""
    target = m[1].strip(' "“”')
    if (not 1 <= len(target) <= 80 or not target.isprintable()
            or SENSITIVE.search(target) or COMPOUND.search(target)
            or re.search(r"搜索|搜一下|再打开|接着|[\\@]|(?:\bsearch\b|\bthen\b)", target, re.I)):
        return ""
    return target


def search_url(query, engine=None):
    return search.url_for(query, engine or search.default_engine())


def shortcut(text):
    """Only take the fast path when the *whole* utterance has one interpretation."""
    scoped = search.targeted(text)
    if scoped and not COMPOUND.search(scoped[1]):
        return "web_search", {"query": literal(scoped[1])}
    if match := TYPE.fullmatch(text):
        if not COMPOUND.search(match[1]):
            return "type_text", {"text": literal(match[1].strip(' "“”'))}
    if match := SEARCH_WEB.fullmatch(text):
        if not COMPOUND.search(match[1]):
            return "web_search", {"query": literal(match[1])}
    match = OPEN.fullmatch(text)
    if not match:
        return
    target = match[1]
    key = normalize(target).replace("2,048", "2048")
    if COMPOUND.search(key):
        return
    if key in BROWSER_NAMES:
        return "open_application", {"name": "browser"}
    site = SITES.get(key.removesuffix("游戏"))
    if site or "." in target or "://" in target:
        return "open_site", {"site": website(site or target)}


def history_cue(text):
    """Ground a model's direction in the user's words, independently of fast-path syntax."""
    from .shortcuts import keyboard
    phrase = text.casefold().strip(" 。,，.！!?？")
    key = keyboard(phrase)
    if key:
        return key[1]["direction"] if key[0] == "browser_history" else None
    if (COMPOUND.search(phrase) or PASSIVE.match(phrase) or SENSITIVE.search(phrase)
            or re.search(r"输入|搜|查|打开|复制|写|翻译|解释|怎么|如何|为什么|不要|别|不想|"
                         r"标签页|选项卡|[两二三四五六七八九十\d]+(?:次|下|步|页)|"
                         r"\b(?:type|search|open|copy|write|explain|how|why|tab|twice|not|never)\b", phrase)):
        return None
    back = re.search(r"后退|回退|退回|往回退|(?:返回|回到|回去).{0,8}(?:页|界面|上一步)|"
                     r"\b(?:go|take me|navigate|bring me) back\b|\bprevious (?:web)?page\b", phrase)
    forward = re.search(r"前进|\b(?:go|move|navigate|take me) forward\b", phrase)
    if bool(back) != bool(forward):
        return "back" if back else "forward"


def interpreted(text, proposal):
    """Translate a read-only intent classification, never a model-written command."""
    if proposal.name == "ignore" and proposal.args == {}:
        return None
    args = proposal.args
    if proposal.name != "intent" or not isinstance(args, dict):
        raise ValueError("invalid_proposal")
    if args.get("kind") in ("history_back", "history_forward"):
        direction = history_cue(text)
        if not direction or args != {"kind": "history_" + direction}:
            raise ValueError("action_mismatch")
        return "浏览器后退" if direction == "back" else "浏览器前进"
    if args == {"kind": "task"}:
        return "任务模式 " + text
    if set(args) not in ({"kind"}, {"kind", "target"}):
        raise ValueError("invalid_intent")
    kind = args["kind"]
    # For named destinations the model classifies the request, never supplies its value.
    bound = destination(text) if kind == "website" else ""
    target = literal(bound or args.get("target"))
    if target not in text or COMPOUND.search(target):
        raise ValueError("action_mismatch")
    if kind == "website":
        # A specific public website was requested. Never accept a guessed URL.
        direct = shortcut("打开" + target)
        if direct and direct[0] == "open_site":
            return "打开" + target
        return "搜索" + target + "，然后执行任务 打开搜索结果中与「" + target + "」匹配的官方网站"
    for action, prefix in (("search", "搜索"), ("click", "点击"), ("move", "移动到")):
        if kind == action:
            return prefix + target
    raise ValueError("invalid_proposal")


def application_request(goal):
    return bool(re.search(r"打开|启动|唤起|应用|软件|工具|程序|\b(?:launch|start|open|app|application|tool)\b",
                          goal, re.I) and not SENSITIVE.search(goal)
                and not re.search(r"卸载|删除|移除|安装程序|\b(?:uninstall|remove|delete)\b", goal, re.I))


def describes_app(target):
    return bool(re.search(r"(?:软件|工具|应用程序|应用|客户端)$|\b(?:tool|application|app|program)\b", target, re.I))


def options(goal, catalog):
    """Bind app choices to indexed identities and site choices to literal user references."""
    names = {"browser"}
    text = normalize(goal).replace("2,048", "2048")
    if catalog:
        for alias in catalog.by_name:
            if len(alias) >= 2 and alias in text:
                try:
                    names.add(catalog.resolve(alias).label)
                except ValueError:
                    pass
    sites = {website(host) for word, host in SITES.items() if word in text}
    for match in re.finditer(r"(?:https://)?[a-z0-9.-]+\.[a-z]{2,24}(?:/[\w./~-]*)?",
                             goal, re.I | re.ASCII):
        try:
            sites.add(website(match[0]))
        except ValueError:
            pass
    return tuple(sorted(names)), tuple(sorted(sites))


def grounded(req, name, args):
    """Do not let page text become a URL, query, keystroke or application name."""
    if name == "open_application" and set(args) == {"name"} and args["name"] in req.apps:
        return
    if name == "open_site" and set(args) == {"site"} and args["site"] in req.sites:
        return
    if name == "web_search" and set(args) == {"query"}:
        query = literal(args["query"])
        if query in req.goal and re.search(r"搜|找|上网|网站|网页|浏览器|search|find|browse|website", req.goal, re.I):
            return
    if name == "type_text" and set(args) == {"text"}:
        text = literal(args["text"])
        if re.search(r'(?:输入(?:文字|文本)?|\btype\b)\s*["“]?' + re.escape(text)
                     + r'(?:["”]|$)', req.goal, re.I):
            return
    raise ValueError("action_mismatch")
