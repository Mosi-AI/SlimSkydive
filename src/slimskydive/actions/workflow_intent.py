"""Explicit requests supported by the long recording shortcut."""
import re
import unicodedata
from dataclasses import dataclass


@dataclass(frozen=True)
class Workflow:
    kind: str
    count: int
    query: str = ""


_NUM = r"(?P<count>10|[1-9一二两三四五六七八九十])"
_GAME = re.compile(
    r"(?:打开|进入|开始|继续|自动|玩|一下|帮我|并且?|然后|在){0,5}"
    r"(?:2048|二[零〇]四八|两千零四十八)(?:小游戏|游戏)?(?:里|中)?"
    r"(?:然后|并且|并|再)?(?:帮我)?(?:开始|自动|连续|接着|继续|连|再|玩|走|操作|移动|滑动|执行){0,6}"
    + _NUM + r"[步部布]"  # SenseVoice sometimes emits 十部 for 十步.
)
_SAVE = r"(?:保存|整理|记录|复制|写入|写|存|放|粘贴|导出)"
_EXPORT = re.compile(
    r"(?:(?:打开|使用|在|用)?(?:谷歌|google|chrome)(?:浏览器)?(?:里|中)?(?:然后|并)?)?"
    r"(?:搜索一下|搜索|搜一下|搜)(?P<query>.{1,60}?)(?:然后|并且|并|再)?(?:把|将)?"
    r"(?P<first>" + _SAVE + r")?(?:搜索到的|搜索的|搜索结果的?|搜索到的结果的?|结果中的?|结果的?)?"
    r"前" + _NUM + r"(?:个|条|家)?(?:搜索结果|结果|网站|网页|网址|链接|url)"
    r"(?:的?(?:网址|链接|url|地址|网站))?(?P<last>" + _SAVE + r")?"
    r"(?:到|在|进|入|至)?(?:一个)?(?:vscode|visualstudiocode)(?:中|里面|里|上)?"
    r"(?:新建|创建|新)?(?:了)?(?:的)?(?:一个|一份|个)?(?:新)?(?:文档|文件|文本文件|文本)?(?:里面|里|中|内|上)?",
    re.I,
)


def match_workflow(text: str) -> Workflow | None:
    if len(text) > 200 or re.search(r"不要|别|取消|不用|停止|不想|改成|改为|[?？]", text):
        return None
    text = unicodedata.normalize("NFKC", text).strip().rstrip("。.!！ ")
    goal = re.sub(r"^(?:请帮我|帮我|请)", "", re.sub(r"[\s,、。]", "", text))
    game = _GAME.fullmatch(goal)
    match = game or _EXPORT.fullmatch(goal)
    if not match:
        return None
    word = match["count"]
    count = int(word) if word.isdecimal() else "一二三四五六七八九十".index(word.replace("两","二")) + 1
    if game:
        return Workflow("2048", count)
    query = match["query"]
    if not (match["first"] or match["last"]) or re.search(r"然后|并且|打开|点击|关闭|删除|保存|执行|再搜", query):
        return None
    spaced = re.search(r"\s*".join(map(re.escape,query)), text)
    return Workflow("export", count, spaced[0] if spaced else query)
