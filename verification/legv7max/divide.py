from pathlib import Path
import os
import random
import subprocess
from run import build, compile_rtl, run

core = os.getenv("LEG_CORE", "performance")
work = build / ("divide_" + core)
work.mkdir(exist_ok=True)
os.chdir(work)
rng = random.Random(0x715)
edge = [0, 1, 2, 3, 4, 7, 16, 0x7fffffff, 0x80000000, 0xffffffff]
pairs = [(x, y) for x in edge for y in edge] + [(rng.getrandbits(32), rng.getrandbits(32)) for _ in range(80)]
# Mode 0 = A32 (udiv/sdiv), Mode 1 = Thumb-2 (udiv/sdiv packed little-endian {hw1, hw0})
variants = [
    (0, 0xe732f110, False),  # A32 UDIV r2, r0, r1
    (0, 0xe712f110, True),   # A32 SDIV r2, r0, r1
    (1, 0xf2f1fbb0, False),  # T32 UDIV r2, r0, r1 (hw0=0xfbb0, hw1=0xf2f1)
    (1, 0xf2f1fb90, True),   # T32 SDIV r2, r0, r1 (hw0=0xfb90, hw1=0xf2f1)
]
total = 0
with open("divide.txt", "w") as f:
    for mode, opcode, signed in variants:
        vec_pairs = pairs if mode == 0 else pairs[:80]
        for x, y in vec_pairs:
            a, b = (v - (1 << 32) if signed and (v >> 31) else v for v in (x, y))
            q = abs(a) // abs(b) if b else 0
            if (a < 0) != (b < 0):
                q = -q
            print(f"{mode} {opcode:x} {x:x} {y:x} {q & 0xffffffff:x}", file=f)
            total += 1
compile_rtl(core, divide=True)
if os.getenv("LEG_SIM") == "verilator":
    log = subprocess.check_output(["obj_" + core + "/Vtb_performance"], text=True)
    print(log)
else:
    run("xsim", core, "-runall")
    log = Path("xsim.log").read_text(errors="replace")
    for line in log.splitlines():
        if "DIV PASS" in line or "Fatal:" in line:
            print(line)
if f"DIV PASS {total}" not in log:
    raise RuntimeError("divider mismatch")
