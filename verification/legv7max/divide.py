from pathlib import Path
import os
import random
import subprocess
from run import build,compile_rtl,run

core=os.getenv("LEG_CORE","performance")
work=build/("divide_"+core)
work.mkdir(exist_ok=True)
os.chdir(work)
rng=random.Random(0x715)
edge=[0,1,2,3,0x7fffffff,0x80000000,0xffffffff]
pairs=[(x,y) for x in edge for y in edge]+[(rng.getrandbits(32),rng.getrandbits(32)) for _ in range(80)]
with open("divide.txt","w") as f:
    for opcode in (0xe732f110,0xe712f110):
        for x,y in pairs:
            a,b=(v-(1<<32) if opcode==0xe712f110 and v>>31 else v for v in (x,y))
            q=abs(a)//abs(b) if b else 0
            if (a<0)!=(b<0):
                q=-q
            print(f"{opcode:x} {x:x} {y:x} {q&0xffffffff:x}",file=f)
compile_rtl(core,divide=True)
if os.getenv("LEG_SIM")=="verilator":
    log=subprocess.check_output(["obj_"+core+"/Vtb_performance"],text=True)
    print(log)
else:
    run("xsim",core,"-runall")
    log=Path("xsim.log").read_text(errors="replace")
if f"DIV PASS {2*len(pairs)}" not in log:
    raise RuntimeError("divider mismatch")
