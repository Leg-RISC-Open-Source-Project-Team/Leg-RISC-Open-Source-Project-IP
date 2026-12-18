from pathlib import Path
import json
import os
import re
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from run import root, build, run

work=build/"tage"
work.mkdir(exist_ok=True)
os.chdir(work)
rtl=root.parents[1]/"cores/radix-max9/rtl"
names=["legv7_pkg","legv7_alu_shifter","legv7_a32_decoder","legv7_t32_decoder","legv7_vfp_unit","max9_core"]
run("xvlog","-sv",*[str(rtl/(n+".sv")) for n in names],str(root/"benchmark/tb_tage.sv"))
run("xelab","tb_tage","-s","tage")
run("xsim","tage","-runall")
log=Path("xsim.log").read_text(errors="replace")
rows={}
for line in log.splitlines():
    if line.startswith("TAGE "):
        _,period,*fields=line.split()
        rows[period]=dict(zip("samples taken base_errors errors base h4 h12 h36 h96".split(),map(int,fields)))
if len(rows)!=6 or "Fatal:" in log or "$finish" not in log:
    raise RuntimeError("incomplete TAGE replay")
if set(rows) != {"0","4","12","32","64","96"} or not rows["96"]["h96"]:
    raise RuntimeError("missing trace or unused long history")
for period, row in rows.items():
    if row["samples"] != 65536 or (period != "0" and row["errors"] >= row["base_errors"]):
        raise RuntimeError(f"prediction regression at period {period}")
Path("tage.json").write_bytes((json.dumps(rows,indent=2)+"\n").encode())
