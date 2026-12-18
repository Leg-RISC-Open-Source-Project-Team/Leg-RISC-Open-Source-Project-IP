"""Run the SoC dual-core firmware with two Max0Plus wrappers."""
from pathlib import Path
import os
import sys
import shutil
import subprocess
from run import root, build, run, verilate

if len(sys.argv)!=2:
    raise SystemExit("usage: plus_smp.py PATH_TO_SOC_CHECKOUT")
soc_root = Path(sys.argv[1]).resolve()

soc = soc_root / "socs/radix-max0-performance"
work = build / "plus_smp"
(work/"sw").mkdir(exist_ok=True, parents=True)
os.chdir(work)
shutil.copyfile(soc/"sw/max0_perf_dual.hex", "sw/max0_perf_dual.hex")
cluster = (soc/"rtl/radix_max0_perf_cluster.sv").read_text(encoding="utf-8")
assert cluster.count("radix_max0_perf_core #(")==1
Path("cluster.sv").write_text(cluster.replace("radix_max0_perf_core #(", "radix_max0_plus_core #("),encoding="utf-8")
cores = root.parents[1]/"cores"
sources = [cores/"radix-embedded3/rtl"/("legv7_"+n+".sv") for n in ("pkg","alu_shifter","a32_decoder","t32_decoder")]
sources += [cores/"radix-max0-performance/rtl"/("radix_max0_perf_"+n+".sv") for n in ("vfp","dual_decoder","core")]
bench = "tb_radix_max0_perf_dual"
tb = (soc/"tb"/(bench+".sv")).read_text(encoding="utf-8")
# Leave the success block before the timeout check. Verilator may execute
# more statements in the same time slot after $finish.
assert tb.count("$finish;")==1 and tb.count("initial begin")==1
tb=tb.replace("initial begin","initial begin : dual_test").replace(
    "$finish;", "$finish; disable dual_test;")
Path("dual.sv").write_text(tb.replace("Radix-Max0Performance","Radix-Max0Plus")
    .replace("Restricted Dual-Decode + Partial Dual-Issue", "Single-Issue")
    .replace("Partial Dual-Issue IPC", "Single-Issue IPC"),encoding="utf-8")
sources += [cores/"radix-max0-plus/rtl/radix_max0_plus_core.sv", "cluster.sv", "dual.sv"]
if os.getenv("LEG_SIM")=="verilator":
    verilate(list(map(str,sources)),bench,"dual")
    result=subprocess.run(["obj_dual/V"+bench],stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True)
    log=result.stdout
    print(log)
    result.check_returncode()
else:
    run("xvlog","-sv",*map(str,sources))
    run("xelab",bench,"-s","dual")
    run("xsim","dual","-runall")
    log = Path("xsim.log").read_text(errors="replace")
for marker in ("[PASS]", "LDREX/STREX=600/600", "4KB COW Faults=1", "0xa7c0de01", "0xA702CAFE"):
    if marker not in log or "Fatal:" in log or log.count("(0 dual)")!=2:
        raise RuntimeError("Max0Plus dual-core regression failed: "+marker)
