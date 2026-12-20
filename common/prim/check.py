from pathlib import Path
import os
import subprocess
import sys

root=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(root/"verification/legv7max"))
from run import build,run

for backend in ["fpga","asic_model"]:
    work=build/("prim_"+backend)
    work.mkdir(exist_ok=True)
    os.chdir(work)
    files=[str(root/line) for line in (root/f"common/prim/{backend}.f").read_text().splitlines()]
    files.append(str(root/"common/prim/tb_prim.sv"))
    if os.getenv("LEG_SIM")=="verilator":
        run("verilator","--binary","--timing","--top-module","tb_prim",
            "-Wno-TIMESCALEMOD","-Werror-WIDTH","-Werror-LATCH",*files)
        log=subprocess.check_output(["obj_dir/Vtb_prim"],text=True)
        print(log)
    else:
        run("xvlog","-sv",*files)
        run("xelab","tb_prim","-s","prim")
        run("xsim","prim","-runall")
        log=Path("xsim.log").read_text(errors="replace")
    if "PRIM PASS" not in log:
        raise RuntimeError(backend)
