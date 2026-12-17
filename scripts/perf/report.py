"""Aggregate only verified outcomes. Count skipped cases in the denominator."""
import json
from pathlib import Path
from statistics import mean, median

from summary import match

root = Path("results/perf")
voice = []
web = []
for file in sorted(root.glob("*.jsonl"), key=lambda p:p.stat().st_mtime):
    rows = [json.loads(line) for line in file.read_text().splitlines()]
    if not rows:
        continue
    if "browser" in rows[0]:
        for browser in ("safari", "chrome"):
            group = [r for r in rows if r["browser"]==browser and r["task"]!="setup"]
            good = [r for r in group if r["ok"]]
            def timing(tasks, field):
                return [r[field] for r in good if r["task"] in tasks and field in r]
            simple = timing(("scroll","back","2048"),"dispatch_ms")
            complex_tasks = ("google","open","bilibili")
            complex_times = timing(complex_tasks,"dispatch_ms")
            observed = timing(complex_tasks,"observed_ms")
            avg = lambda values: round(mean(values)) if values else "—"
            web.append([file.stem,browser,len(group),f"{len(good)}/12",
                        f"{sum(0<=x<500 for x in simple)}/8",avg(complex_times),avg(observed)])
    else:
        simple = [x for x in rows if x['group'] in ('launch','2048','scroll','back')]
        times=[r['dispatch_ms'] for r in simple if match(r)]
        exact=lambda lang:sum(r['exact'] for r in rows if r['lang']==lang)
        voice.append([file.stem, len(rows), f"{exact('zh')}/17",f"{exact('en')}/17",
                      f"{len(times)}/22",f"{sum(0<=x<300 for x in times)}/22",
                      median(times) if times else "—"])


def table(header, data):
    return "\n".join("| " + " | ".join(map(str,row)) + " |" for row in
                     [header,["---"]*len(header)]+data)


release = Path("results/perf/selected.txt")
selected = release.read_text().strip() if release.exists() else "webvoice2"
active = [json.loads(line) for line in (root/f"{selected}.jsonl").read_text().splitlines()] if (root/f"{selected}.jsonl").exists() else []
text = """# SlimSkydive 语音与浏览器性能记录

## 语音回放

同一批 34 条 macOS 合成语音以 24 kHz、每包 2048 个采样点实时输入会话。以最后一个超过 −42 dBFS 的 10 毫秒音频段末尾为句尾。使用应用的 Silero、SenseVoice、会话和命令匹配，拦截系统动作与远程模型调用。转写完全匹配忽略大小写、空格和标点。简单指令只计 8 条启动、8 条方向键、4 条滚动、2 条回退。句尾前抢跑不计入速度达标数。延迟单位为毫秒。

""" + table(["轮次","条数","中文","英文","简单动作正确","正确且 <300","正确派发中位数"],voice) + """

## 真实浏览器

每种浏览器计划 12 步，包括 Google 搜索、打开两条内容、两次回退、两个方向滚动、B 站搜索和四次 2048 操作。未执行的步骤不算成功。Safari 用新建无痕窗口，Chrome 用临时配置目录和无痕窗口。网页动作只发往经过验证的前台窗口。检查文档域名、搜索结果、链接位置或棋盘数字总和的变化。浏览器轮次没有请求 DMXAPI，未测复杂视觉模型兜底。web1 从文本开始，webvoice 从合成语音句尾开始。测试进程对按键使用限定 PID 的投递，网页命令使用 Python 执行器。派发耗时到输入事件发送完毕，可见结果耗时包括网络和网页加载及验证。各项均值只计算成功步骤。原始记录中的 wall_ms 包含音频播放及测试等待。

""" + table(["轮次","浏览器","已测","验证成功","简单派发 <500","复杂派发均值","复杂可见结果均值"],web) + """

真实麦克风、说话人口音、噪声、网络和系统负载可能改变结果。早期 web1 对 B 站本地化链接的判断不完整，保留原始失败。定时指标与成功率分别统计，单次派发达标不表示任务完成达标。每行保留在同名 JSONL 中。
"""
if len(active) == 24 and all(r["ok"] for r in active):
    simple=[r for r in active if r['task'] in ("2048","scroll","back") and r["ok"]]
    complex_gui=[r for r in active if r['task'] in ("google","open","bilibili") and r["ok"]]
    text+=f"""
## {selected} 逐步复核

- 真正执行并验证了 {len(simple)+len(complex_gui)}/24 步。按步骤计数，没有把网页打开和页面内容读取混合成一次成功。
- 16 个简单动作中，{sum(0<=r['first_ms']<300 for r in simple)} 个在 300 毫秒内到达执行器，{sum(0<=r['dispatch_ms']<300 for r in simple)} 个在 300 毫秒内完成事件派发，{sum(r['observed_ms']<500 for r in simple)} 个在 500 毫秒内观察到网页变化。
- 8 个复杂步骤从语音句尾到事件派发平均 {mean(r['dispatch_ms'] for r in complex_gui):.0f} 毫秒，到页面验证平均 {mean(r['observed_ms'] for r in complex_gui):.0f} 毫秒。
- 浏览器测试使用 Google 的 Python 文档搜索、B 站的小林说搜索和 2048game.com。为保护个人浏览器，测试没有向真实桌面投递全局按键或保存网页截图。
- 早期 JSON 中回退的 expected 标签写作 cmd+left，实际代码和打分都使用 cmd+[，已在 cases.json 修正。
"""
(root/"README.md").write_text(text)
print(text)
