"""Strict comparison including initial state, both retirement slots and final PC."""
import struct
import zlib
import json
import re
from pathlib import Path


def read(path):
    return [json.loads(line) for line in Path(path).read_text().splitlines()]


def check(cases, selected=None):
    report = {}
    stress = {}
    manifest = json.loads(Path("manifest.json").read_text())
    targets = [("performance", 2), ("plus", 1), ("ultra", 4)]
    if selected=="base" or (not selected and Path("base.log").exists()):
        targets.append(("base",2))
    for core, width in targets:
        if selected and core!=selected:
            continue
        log = Path(core+".log").read_text(errors="replace")
        if "Fatal:" in log or "ERROR:" in log or "$finish" not in log:
            raise RuntimeError(core+" simulation did not finish cleanly")
        if width>1 and core!="base":
            expected={(v,s) for v in (4,8,16) for s in (1,2,3)} | {(12,0),(24,0)}
            passed={(int(v),int(s)) for v,s in re.findall(r"EXCEPTION PASS (\d+) (\d+)",log)}
            if expected!=passed:
                raise AssertionError(f"{core} missing exceptions {expected-passed}")
            fields=re.search(r"STRESS ((?:\d+ ){10}\d+)",log)
            keys="cycles branches redirects tagged history4 history12 history36 history96 history192 lost_cycles completed_gaps"
            stats=dict(zip(keys.split(),map(int,fields[1].split())))
            if not stats["tagged"] or stats["tagged"]!=sum(stats["history"+str(h)] for h in (4,12,36,96,192)):
                raise AssertionError("TAGE provider accounting")
            stress[core]=stats
        results = {}
        for name in cases:
            if (core=="base" and not name.startswith(("v7_", "rand_", "carry_loop", "thumb", "fp64"))) or (core=="plus" and name.startswith("fp64")):
                continue
            golden = read(name+".gold")
            if name.startswith("rand_") and len(golden)-1 != (3086 if "_a32_" in name else 3089):
                raise AssertionError(name+" incomplete random stream")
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
            raw=Path(name+".gold.mem").read_bytes()
            words=Path(trace+".mem").read_text().splitlines()
            memory=b"".join(struct.pack("<I",int(w,16)) for w in words)
            if len(raw)!=266240 or len(memory)!=len(raw):
                raise AssertionError(trace+" incomplete memory image")
            if raw!=memory:
                i=next(i for i,(a,b) in enumerate(zip(raw,memory)) if a!=b)
                address=i if i<4096 else 0x40000000+i-4096
                raise AssertionError(f"{trace} memory {address:#x}: QEMU {raw[i]:02x}, RTL {memory[i]:02x}")
            metrics["crc32"]=f"{zlib.crc32(raw):08x}"
            if name=="peak":
                if window*width!=1024 or peak!=width:
                    raise AssertionError(f"{trace} unexpected 1024-instruction window {window}")
                metrics.update(window_cycles=window, window_ipc=1024/window)
            if width>=2:
                counts=re.search(r"PACKETS "+re.escape(trace)+r"\s+(\d+) (\d+)",log)
                if width==4:
                    metrics.update(quad_packets=int(counts[1]),packets=int(counts[2]))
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
                if metrics["max_dispatch"]>width or occupancy>(16 if core=="base" else 64 if width==4 else 32) or issue>(6 if width==4 else 5):
                    raise AssertionError(trace+" exceeded architecture limits")
                if name=="fill" and occupancy!=(64 if width==4 else 32):
                    raise AssertionError(trace+" never filled ROB")
                if name=="page" and width==4 and metrics["quad_packets"]:
                    raise AssertionError("four-wide dispatch crossed a page")
                if name=="line" and width==4 and not metrics["quad_packets"]:
                    raise AssertionError("cross-line RAW/WAW packet never dispatched")
                if name=="slot4" and metrics["max_dispatch"]!=2:
                    raise AssertionError("fourth-slot branch must fall back to two")
                if name=="ports" and width==4 and issue!=6:
                    raise AssertionError("Ultra six-way issue coverage missing")
            if width>=2 and name=="memory":
                metrics["wait_states"]={}
                for delay in (10,30,60,-1):
                    delayed=core+"_memory_"+str(delay)+".rtl"
                    if read(delayed)!=actual or Path(delayed+".mem").read_bytes()!=Path(trace+".mem").read_bytes():
                        raise AssertionError(delayed+" architectural drift")
                    elapsed=int(re.search(r"RESULT "+re.escape(delayed)+r"\s+\d+ (\d+)",log)[1])
                    stalls=int(re.search(r"STALL "+re.escape(delayed)+r"\s+(\d+)",log)[1])
                    if elapsed!=cycles+stalls or stalls<=0 or (delay>0 and stalls!=96*delay):
                        raise AssertionError(delayed+" wrong delay")
                    metrics["wait_states"][str(delay)]={"cycles":elapsed,"stalls":stalls}
            results[name]=metrics
            print(core,name,metrics)
        report[core]=results
    if not report:
        raise ValueError(selected)
    Path("stress.json").write_text(json.dumps(stress,indent=2)+"\n")
    Path("results.json").write_text(json.dumps(report,indent=2)+"\n")
