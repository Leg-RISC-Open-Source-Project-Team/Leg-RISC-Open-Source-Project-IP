"""Strict comparison including initial state, both retirement slots and final PC."""
import json
import re
from pathlib import Path


def read(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines()]


def check(cases):
    report = {}
    manifest = json.loads(Path("manifest.json").read_text())
    for core, width in (("performance", 2), ("plus", 1), ("ultra", 4)):
        log = Path(core+".log").read_text(errors="replace")
        if "Fatal:" in log or "ERROR:" in log or "$finish" not in log:
            raise RuntimeError(core+" simulation did not finish cleanly")
        results = {}
        for name in cases:
            golden = read(name+".gold")
            trace = core+"_"+name+".rtl"
            actual = read(trace)
            if len(actual) != len(golden) or len(actual)<2 or golden[-1]["r"][15]!=manifest[name]:
                raise RuntimeError(f"{trace}: length or stop PC mismatch {len(actual)} / {len(golden)}")
            for i, (a,b) in enumerate(zip(actual,golden)):
                for key in ("step","exec_pc","r","psr","s","fpscr"):
                    if a[key]!=b[key]:
                        raise AssertionError(f"{trace} step {i} {key}: RTL {a[key]} QEMU {b[key]}")
            match = re.search(r"RESULT "+re.escape(trace)+r"\s+(\d+) (\d+) (-?\d+) (\d+)",log)
            steps, cycles, window, peak = map(int,match.groups())
            if steps!=len(actual)-1 or peak>width or cycles*width<steps:
                raise AssertionError(trace+" invalid counters")
            metrics = dict(steps=steps, cycles=cycles, observed_retire_width=peak)
            if name=="peak":
                if window*width!=1024 or peak!=width:
                    raise AssertionError(f"{trace} unexpected 1024-instruction window {window}")
                metrics.update(window_cycles=window, window_ipc=1024/window)
            if width>=2:
                front = re.search(r"FRONT "+re.escape(trace)+r"\s+(\d+) (\d+) (\d+) (\d+) (\d+)",log)
                br, misses, providers, fills, uses = map(int,front.groups())
                metrics.update(branches=br,redirects=misses,tagged=providers,fills=fills,buffer_uses=uses)
                if name=="peak" and not (fills and uses):
                    raise AssertionError("prefetch path idle")
                if name=="pattern" and not (providers and br):
                    raise AssertionError("TAGE did not supply a tagged prediction")
                dispatch = re.search(r"DISPATCH "+re.escape(trace)+r"\s+(\d+)",log)
                metrics.update(max_dispatch=int(dispatch[1]))
                backend = re.search(r"BACKEND "+re.escape(trace)+r"\s+(\d+) (\d+) (\d+)",log)
                issue, occupancy, ooo = map(int,backend.groups())
                metrics.update(max_issue=issue, max_rob=occupancy, out_of_order=ooo)
                if metrics["max_dispatch"]>width or occupancy>16 or issue>(6 if width==4 else 5):
                    raise AssertionError(trace+" exceeded architecture limits")
                if name=="ports" and width==4 and issue!=6:
                    raise AssertionError("Ultra six-way issue coverage missing")
            results[name]=metrics
            print(core,name,metrics)
        report[core]=results
    Path("results.json").write_text(json.dumps(report,indent=2)+"\n")
