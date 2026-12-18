import os
from pathlib import Path
import subprocess
from run import build, compile_rtl, run

for core in os.getenv("LEG_CORE","performance ultra").split():
    if core not in ("performance","ultra"):
        raise ValueError(core)
    work = build / ("lsu_" + core)
    work.mkdir(exist_ok=True)
    os.chdir(work)
    compile_rtl(core, lsu=True)
    if os.getenv("LEG_SIM")=="verilator":
        log=subprocess.check_output(["obj_"+core+"/Vtb_performance"], text=True)
        print(log)
    else:
        run("xsim",core,"-runall")
        log=Path("xsim.log").read_text(errors="replace")
    if "LSU PASS" not in log:
        raise RuntimeError(core + " LSU failed")
