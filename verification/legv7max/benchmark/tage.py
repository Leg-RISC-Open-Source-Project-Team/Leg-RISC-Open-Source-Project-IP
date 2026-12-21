from pathlib import Path
import json
import os
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from run import root, build, run

work=build/"tage"
work.mkdir(exist_ok=True)
os.chdir(work)
rtl=root.parents[1]/"cores/radix-max9/rtl"
names=["legv7_pkg","legv7_alu_shifter","legv7_a32_decoder","legv7_t32_decoder",
       "leg_fast_div","leg_bp_tagescl","leg_dsb_cache","leg_mmu_tlb",
       "leg_cache_hier","max9_core"]
run("xvlog","-sv",*[str(rtl/(n+".sv")) for n in names[:4]],
    str(root.parents[1]/"common/legv7/leg_vfp_fpu.sv"),
    *[str(rtl/(n+".sv")) for n in names[4:]],str(root/"benchmark/tb_tage.sv"))
run("xelab","tb_tage","-s","tage")
run("xsim","tage","-runall")
log=Path("xsim.log").read_text(errors="replace")
rows={}
for line in log.splitlines():
    if line.startswith("TAGE "):
        _,period,*fields=line.split()
        rows[period]=dict(zip("samples taken base_errors errors base h4 h12 h36 h96 h192".split(),map(int,fields)))
if len(rows)!=7 or "Fatal:" in log or "$finish" not in log:
    raise RuntimeError("incomplete TAGE replay")
if set(rows) != {"0","4","12","32","64","96","192"} or not rows["192"]["h192"]:
    raise RuntimeError("missing trace or unused 192-bit long history")
for period, row in rows.items():
    if row["samples"] != 65536 or (period != "0" and row["errors"] >= row["base_errors"]):
        raise RuntimeError(f"prediction regression at period {period}")
Path("tage.json").write_bytes((json.dumps(rows,indent=2)+"\n").encode())
print("TAGE_192 PASS", {k: v["errors"] for k, v in rows.items()})
