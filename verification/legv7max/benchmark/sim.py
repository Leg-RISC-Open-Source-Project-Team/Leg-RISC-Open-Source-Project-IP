from pathlib import Path
import os
import sys
import re
import hashlib
import shutil
import subprocess

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from run import root, build, compile_rtl, run

core=sys.argv[1]
assert core in ("plus","performance","ultra")
work=build/(core+("_ooo" if os.getenv("LEG_OOO")=="1" else ""))
work.mkdir(exist_ok=True)
os.chdir(work)
shutil.copyfile(build/"cm.hex","cm.hex")
if "reuse" not in sys.argv:
    compile_rtl(core,True)
run("xsim",core+"_bench","-runall")
log = Path("xsim.log").read_text(errors="replace")
passed = re.findall(r"COREMARK PASS cycles=(\d+) inst=(\d+)", log)
if len(passed)!=1 or "Fatal:" in log or "ERROR:" in log or "$finish" not in log:
    raise RuntimeError("CoreMark failed")
cycles, retired = map(int, passed[0])
if os.getenv("LEG_STRICT")=="1":
    digest = hashlib.sha256((build/"cm.bin").read_bytes()).hexdigest()
    if digest != "b3a4184c9ec7a609da9a67d7c328f33d3021a56e75582cba06e06ab3f136192e":
        raise ValueError("Strict comparison requires the pinned GCC 14.2.1 Armv7-A image")
    data = bytes.fromhex("".join(x for x in Path("cm.hex").read_text().split()))
    image = b"".join(data[i:i+4][::-1] for i in range(0,len(data),4))
    binary = (build/"cm.bin").read_bytes()
    if image != binary+b"\0"*(-len(binary)%4):
        raise ValueError("Simulator image differs from cm.bin")
    ooo = os.getenv("LEG_OOO")=="1"
    if os.getenv("LEG_SYNC")=="1" or "reuse" in sys.argv or (ooo and core=="plus"):
        raise ValueError("Strict comparisons require a fresh default or tagged-read build")
    baseline = ({"performance":402465,"ultra":397577} if ooo else
                {"plus":308830,"performance":206467,"ultra":186669})[core]
    if retired != 295635 or cycles<=0 or cycles>baseline:
        raise RuntimeError(f"{core} regression: {retired} instructions, {cycles} cycles vs {baseline}")
    print("Strict comparison passed", core, cycles, baseline)
