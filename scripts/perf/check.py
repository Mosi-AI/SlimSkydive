"""Evaluate a paired replay/browser run against the release criteria. Never deploy on failure."""
import json
import sys
from collections import Counter
from pathlib import Path
from statistics import mean, median

from summary import match

ROOT = Path("results/perf")


def read(label):
    return [json.loads(line) for line in (ROOT / (label + ".jsonl")).read_text().splitlines()]


def evaluate(voice, web, reference):
    checks = {}
    key = lambda r: (r["lang"], r["group"], r["text"])
    checks["same voice cases"] = Counter(map(key, voice)) == Counter(map(key, reference)) and len(voice) == 34
    for lang in ("zh", "en"):
        count = lambda rows: sum(r["exact"] for r in rows if r["lang"] == lang)
        checks[f"{lang} ASR retained"] = count(voice) >= count(reference)
    checks["no action on negation"] = all(not r["actions"] for r in voice if r["group"] == "negative")
    # Both compound controls explicitly request opening a browser before a search.
    # Offline mode can prepare that browser, but cannot verify completion of the search.
    checks["compound only prepares requested browser"] = all(
        len(r["actions"]) <= 1 and all(
            verb == "open_app" and args.get("text") in ("Google Chrome", "Safari")
            for verb, args, _ in r["actions"])
        for r in voice if r["group"] == "compound"
    )
    simple = [r for r in voice if r["group"] in ("launch", "2048", "scroll", "back")]
    delays = [r["dispatch_ms"] for r in simple if match(r)]
    checks["22 simple voice actions <300 ms"] = len(delays) == 22 and all(0 <= d < 300 for d in delays)
    expected = Counter(google=1, open=2, back=2, scroll=2, bilibili=1, **{"2048":4})
    for name in ("safari", "chrome"):
        checks[name + " coverage"] = Counter(r["task"] for r in web if r["browser"] == name) == expected
    good = [r for r in web if r["ok"] and r.get("transcript") and r.get("observed_ms") is not None]
    checks["verified browser success >=95%"] = len(web) == 24 and len(good) / 24 >= .95
    simple_gui = [r["dispatch_ms"] for r in good if r["task"] in ("2048", "back", "scroll")]
    complex_gui = [r["dispatch_ms"] for r in good if r["task"] in ("open", "google", "bilibili")]
    checks["simple GUI dispatch <500 ms"] = bool(simple_gui) and all(0 <= d < 500 for d in simple_gui)
    checks["complex GUI mean dispatch <1500 ms"] = bool(complex_gui) and min(complex_gui) >= 0 and mean(complex_gui) < 1500
    return dict(checks=checks, voice_median_ms=median(delays) if delays else None,
                verified_browser_steps=len(good), passed=all(checks.values()))


if __name__ == "__main__":
    voice, web, reference = sys.argv[1:]
    result = evaluate(read(voice), read(web), read(reference))
    print(json.dumps(result, ensure_ascii=False, indent=2))
    sys.exit(0 if result["passed"] else 1)
