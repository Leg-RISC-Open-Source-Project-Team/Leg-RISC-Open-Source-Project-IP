"""Build the public RTL top from the same source list as make lint."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(root/"verification/legv7max"))
from run import run, verilate

defines = {
    "radix-embedded0": ["THUMB_RESET"],
    "radix-embedded0plus": ["THUMB_RESET", "E0PLUS"],
    "radix-embedded3": ["THUMB_RESET", "E3"],
    "radix-rt4": ["RT4"],
    "radix-max0": ["MAX0"],
    "radix-max0-plus": ["MAX0", "PERF"],
    "radix-max0-performance": ["MAX0", "PERF"],
    "radix-max9": [],
    "radix-max9-performance": ["M9P"],
    "radix-max9-ultra": ["M9U"],
}
parser = argparse.ArgumentParser()
parser.add_argument("cpu", choices=defines)
args = parser.parse_args()
cpu = args.cpu
variables = dict(re.findall(r"^(\S+) := (.+)$", (root/"Makefile").read_text(), re.M))
flags = ["CPU_TOP="+variables["TOP_"+cpu], *defines[cpu]]
# Keep standalone IP copies in sync without introducing cross-repo includes.
if cpu in ("radix-rt4","radix-max9"):
    for unit in ("legv7_pkg.sv","legv7_alu_shifter.sv","legv7_a32_decoder.sv","legv7_t32_decoder.sv"):
        ref = root/"cores/radix-embedded3/rtl"/unit
        if ref.read_text() != (root/"cores"/cpu/"rtl"/unit).read_text():
            raise RuntimeError(f"{cpu} diverges from {ref.name}")
sources = [str(root/f) for f in variables["RTL_"+cpu].split()]
if cpu.startswith("radix-max9-"):
    manifest=root/"cores"/cpu/(cpu.replace("-", "_")+".core")
    body=manifest.read_text()
    paths=re.findall(r"^      - (.+[.]sv)$",body,re.M)
    if [str((manifest.parent/f).resolve()) for f in paths]!=sources or (
        "toplevel: "+variables["TOP_"+cpu] not in body
    ):
        raise RuntimeError("IP manifest disagrees with Makefile: "+cpu)
sources.append(str(root/"verification/legacy/tb_legacy.sv"))
work = root/"verification/legv7max/build"/cpu
work.mkdir(parents=True, exist_ok=True)
os.chdir(work)
if os.getenv("LEG_SIM")=="verilator":
    verilate(sources, "tb_legacy", "cpu", flags)
    log=subprocess.check_output(["obj_cpu/Vtb_legacy"],text=True)
    print(log)
else:
    # Windows batch launchers split macro values at '='.
    source=Path(sources.pop()).read_text()
    header="".join("`define "+flag.replace("="," ")+"\n" for flag in flags)
    Path("smoke.sv").write_text(header+source)
    run("xvlog","-sv",*sources,"smoke.sv")
    run("xelab","tb_legacy","-s","smoke")
    run("xsim","smoke","-runall")
    log=Path("xsim.log").read_text(errors="replace")
if "LEGACY PASS" not in log or "Fatal:" in log:
    raise RuntimeError(cpu+" failed")
