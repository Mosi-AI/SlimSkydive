"""Show offline replay results. No missing or premature actions count as a pass."""
import json
from pathlib import Path
import statistics
import sys


def match(row):
    actions = row["actions"]
    verb, arg = row["expected"]
    if verb == "none":
        return not actions
    if len(actions) != 1:
        return False
    v, args, _ = actions[0]
    if verb == "scroll":
        return args.get("keys") == ["page"+arg] or (v == "scroll" and args["dy"]*(1 if arg=="down" else -1)>0)
    if verb == "hotkey":
        return args.get("keys") == ["cmd","["]
    if verb == "open_app":
        return v == verb and args.get("text") == arg
    return verb == v == "press" and args["keys"] == [arg]


def summarize(path):
    rows = [json.loads(line) for line in Path(path).read_text().splitlines()]
    print(path, "n", len(rows))
    for lang in ("zh","en"):
        group = [x for x in rows if x["lang"] == lang]
        if not group:
            continue
        simple = [x for x in group if x["group"] in ("launch","2048","back","scroll")]
        delays = [r["dispatch_ms"] for r in simple if match(r)]
        final = [r["final_ms"] for r in group if r["final_ms"] is not None]
        print(lang,"exact",sum(r["exact"] for r in group),"/",len(group),
              "median final",statistics.median(final) if final else None,
              "simple correct",len(delays),"/",len(simple),
              "0..299ms",sum(0<=x<300 for x in delays),"delays",delays)
        for row in group:
            if not row["exact"] or (row["group"]=="negative" and row["actions"]):
                print(row["text"],"=>",row["transcript"],row["actions"])


if __name__=="__main__":
    for path in sys.argv[1:]:
        summarize(path)
