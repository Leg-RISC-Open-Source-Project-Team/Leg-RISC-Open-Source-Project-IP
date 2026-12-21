"""XSIM Dhrystone 2.1, pinned external sources. Only replace timer and reporting."""
from pathlib import Path
import os
import subprocess
import struct
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
from run import build, compile_rtl, run

src = Path(sys.argv[1]).resolve()
rev = "0ddff533cc9052c524990d5ace4560372053314b"
if subprocess.check_output(["git", "-C", src, "rev-parse", "HEAD"], text=True).strip() != rev:
    raise ValueError("Expected sifive/benchmark-dhrystone " + rev)
core = sys.argv[2]
if core not in ("performance", "ultra", "plus"):
    raise ValueError(core)
work = build / ("dhry_" + core)
work.mkdir(exist_ok=True)
os.chdir(work)
for name in ("dhry.h", "dhry_1.c", "dhry_2.c"):
    Path(name).write_bytes(subprocess.check_output(["git", "-C", src, "show", rev + ":" + name]))
p = Path("dhry_1.c")
s = p.read_text()
s = s[:s.index("/* Start timer")] + """
  volatile unsigned *mail = (volatile unsigned *)0x4003ff00;
  mail[0] = 1;
  """ + s[s.index("for (Run_Index = 1"):s.index("/* Stop timer")] + """
  mail[0] = 2;
  mail[1] = Int_Glob == 5 && Bool_Glob == 1 && Ch_1_Glob == 'A' &&
    Ch_2_Glob == 'B' && Arr_1_Glob[8] == 7 && Arr_2_Glob[8][7] == Number_Of_Runs+10 &&
    Int_1_Loc == 5 && Int_2_Loc == 13 && Int_3_Loc == 7 && Enum_Loc == Ident_2 &&
    Ptr_Glob->variant.var_1.Int_Comp == 17 && Next_Ptr_Glob->variant.var_1.Int_Comp == 18 &&
    Ptr_Glob->variant.var_1.Enum_Comp == Ident_3 && Next_Ptr_Glob->variant.var_1.Enum_Comp == Ident_2 &&
    !strcmp(Str_1_Loc,"DHRYSTONE PROGRAM, 1'ST STRING") &&
    !strcmp(Str_2_Loc,"DHRYSTONE PROGRAM, 2'ND STRING");
  mail[2] = Number_Of_Runs;
  mail[0] = 3;
  for (;;) {}
}

""" + s[s.index("\nProc_1 (Ptr_Val_Par)"):]
p.write_text(s)
Path("port.c").write_text("""
static unsigned heap[128], top;
void *malloc(unsigned n) { unsigned pos=top; top+=(n+3)/4; return heap+pos; }
int printf(const char *fmt, ...) { return 0; }
char *strcpy(char *d, const char *s) { char *r=d; while ((*d++=*s++)) {} return r; }
int strcmp(const char *x,const char *y) {
    while (*x && *x==*y) { ++x; ++y; }
    return (unsigned char)*x-(unsigned char)*y;
}
void *memcpy(void *d,const void *s,unsigned n) {
    unsigned i;
    for (i=0;i<n;i++) ((char*)d)[i]=((const char*)s)[i];
    return d;
}
""")
run("arm-none-eabi-gcc", "-std=gnu89", "-O2", "-march=armv7-a", "-marm",
    "-mno-unaligned-access", "-ffreestanding", "-nostdlib", "-DTIME", "-DDHRY_ITERS=100",
    "-T"+str(here/"link.ld"), str(here/"start.S"), "dhry_1.c", "dhry_2.c", "port.c",
    "-lgcc", "-o", "dhry.elf")
run("arm-none-eabi-objcopy", "-O", "binary", "dhry.elf", "dhry.bin")
data = Path("dhry.bin").read_bytes()
Path("cm.hex").write_text("".join("%08x\n"%x for x, in struct.iter_unpack("<I",data+b"\0"*(-len(data)%4))))
compile_rtl(core, True)
run("xsim", core+"_bench", "-testplusarg", "DHRY", "-runall")
log = Path("xsim.log").read_text(errors="replace")
if ("DHRYSTONE PASS" not in log or "runs=100" not in log or "$finish" not in log
        or "Fatal:" in log or "ERROR:" in log):
    raise RuntimeError("Dhrystone failed")
