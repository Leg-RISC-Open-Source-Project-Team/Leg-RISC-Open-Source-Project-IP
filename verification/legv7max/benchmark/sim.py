from pathlib import Path
import os
import sys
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
if "COREMARK PASS" not in Path("xsim.log").read_text(errors="replace"):
    raise RuntimeError("CoreMark failed")
