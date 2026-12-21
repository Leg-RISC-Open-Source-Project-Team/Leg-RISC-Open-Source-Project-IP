"""Build the shared ISA workloads, collect QEMU RSP states and compare XSIM."""
import json
import os
import re
import shutil
import socket
import struct
import subprocess
import sys
from pathlib import Path

import qemu_rsp

root = Path(__file__).resolve().parent
build = root / "build"
build.mkdir(exist_ok=True)

def run(exe, *args):
    program = shutil.which(exe)
    if not program:
        raise SystemExit("Missing from PATH: " + exe)
    subprocess.run([program, *args], check=True)

def verilate(files, bench, core, defines=()):
    # Ubuntu 24.04 Verilator rejects input defaults. Every such port is
    # driven explicitly. Strip only those initializers in build copies.
    for i,source in enumerate(files):
        path=Path(source)
        body=path.read_text(encoding="utf-8")
        normalized=re.sub(r"(?m)^([ \t]*input\s+logic[^,\n=]*)=\s*[\w']+(?=,|$)",r"\1",body)
        if normalized!=body:
            Path(path.name).write_text(normalized,encoding="utf-8")
            files[i]=path.name
    compiler=shutil.which("verilator-cli") or "verilator"
    version=subprocess.check_output([compiler,"--version"],text=True)
    # 5.006 must statically unroll the ROB wakeup loop before NBA lowering.
    extra=["--unroll-stmts","400000"] if "5.006" in version else []
    run(compiler,"--binary","--timing","-j","2","--unroll-count","1024",*extra,
        "-I"+str(root),"-DLEG_LSU_WAIT","-Wno-fatal","-Wno-lint","-Wno-BLKANDNBLK","-Wno-UNOPTFLAT",
        "--Mdir","obj_"+core,"--top-module",bench,
        *("-D"+flag for flag in defines), *(["-DULTRA"] if core=="ultra" else []), *files)

def compile_rtl(core, benchmark=False, lsu=False, divide=False):
    big = core != "plus"
    cpu = "radix-max9" if big else "radix-max0-performance"
    shared = cpu if big else "radix-embedded3"
    base = (root.parents[1]/"cores").as_posix()+"/"
    files = [base+shared+"/rtl/legv7_"+n+".sv" for n in ("pkg","alu_shifter","a32_decoder","t32_decoder")]
    if big:
        files.append(str(root.parents[1]/"common/legv7/leg_vfp_fpu.sv"))
    modules = ["leg_fast_div","leg_bp_tagescl","leg_dsb_cache","leg_mmu_tlb","leg_cache_hier","max9_core"] if big else [
        "radix_max0_perf_vfp","radix_max0_perf_dual_decoder","radix_max0_perf_core"]
    files.extend(base+cpu+"/rtl/"+n+".sv" for n in modules)
    top = "radix-max9-performance" if big else "radix-max0-plus"
    if core=="base":
        top = "radix-max9"
    if core=="ultra":
        top = "radix-max9-ultra"
    files.append(base+top+"/rtl/"+top.replace("-","_")+"_core.sv")
    bench = "tb_performance" if big else "tb_plus"
    flags = ["-d","ULTRA"] if core=="ultra" else []
    defines = ["LSU_TEST"] if lsu else (["BENCHMARK"] + (["BIG_CORE"] if big else [])) if benchmark else []
    if os.getenv("LEG_SYNC")=="1" and core in ("performance","ultra"):
        defines.append("SYNC_TEST")
    if divide:
        defines.append("DIV_TEST")
    if core=="base":
        defines.append("BASE_MAX9")
    if benchmark and big and os.getenv("LEG_OOO")=="1":
        defines.append("BENCH_OOO")
    if os.getenv("LEG_SIM")=="verilator":
        verilate(files+[str(root/(bench+".sv"))],bench,core,defines)
        return
    run("xvlog", "-sv","-i",str(root),*[arg for key in defines for arg in ("-d",key)], "-d","LEG_LSU_WAIT", *flags, *files, str(root/(bench+".sv")))
    run("xelab", bench, "-s", core+("_bench" if benchmark else ""))

# All cases start in ARM state. Terminate at a known address, never by prefix matching.
cases = {
    "fp64_alias": """movw r0,#0x9000
movt r0,#0x4000
movw r4,#0x3344
movt r4,#0x1122
movw r5,#0x7788
movt r5,#0x5566
str r4,[r0,#0]
str r5,[r0,#4]
str r4,[r0,#8]
str r5,[r0,#12]
vldr d0,1f
vldr d1,2f
vstr d1,[r0,#16]
vdiv.f64 d3,d0,d1
vstr d3,[r0,#0]
vldr d4,[r0,#16]
ldr r1,[r0,#4]
ldrb r2,[r0,#5]
ldrh r3,[r0,#6]
vldr d5,[r0,#4]
mul r6,r4,r5
strb r6,[r0,#5]
vldr d6,[r0,#0]
mul r7,r6,r5
strh r7,[r0,#6]
vldr d7,[r0,#0]
mov r9,#2
mov r10,#2
mul r8,r9,r10
add r8,r0,r8
movw r11,#0xbeef
movt r11,#0xdead
str r11,[r8]
vldr d8,[r0,#0]
vmov r2,r3,d5
vmov r4,r5,d6
vmov r6,r7,d7
vmov r8,r9,d8
b 3f
.align 3
1: .double 3.141592653589793
2: .double 2.718281828459045
.align 2
3: nop""",
    "fp64_mem": """movw sp,#0x8000
movt sp,#0x4000
vldr d0,1f
vldr d1,2f
vadd.f64 d2,d0,d1
vstr d2,[sp,#-16]
vldr d3,[sp,#-16]
vpush {d0-d3}
vpop {d4-d7}
vstmia sp,{d4-d7}
vldmia sp,{d8-d11}
cmp r0,r0
vaddne.f64 d8,d8,d9
vaddeq.f64 d10,d10,d11
vmov r2,r3,d8
vmov r4,r5,d10
adr r0,3f
add r0,r0,#1
bx r0
.align 3
1: .double 3.141592653589793
2: .double 2.718281828459045
.thumb
.align 2
3: vldr d12,4f
vpush {d12}
vpop {d13}
vmov r6,r7,d13
b 5f
.align 3
4: .double -1.618033988749895
.align 2
5: nop""",
    "fp64_flags": """movw r0,#0xffff
movt r0,#0x7f7f
vmov s0,r0
vmov.f32 s1,#2.0
vmul.f32 s2,s0,s1
vmrs r2,fpscr
mov r0,#1
vmov s3,r0
vadd.f32 s4,s1,s3
vmov.f32 s5,#0.5
vmul.f32 s6,s3,s5
vsub.f32 s7,s2,s2
vmrs r3,fpscr
mov r0,#0x400000
vmsr fpscr,r0
vadd.f32 s4,s1,s3
vmov r4,s4
vmrs r5,fpscr
mov r1,#0
vmov s0,r1
vdiv.f32 s2,s1,s0
vmrs r6,fpscr
vmov.f64 d10,#2.0
vmov.f64 d11,#3.0
vmul.f64 d12,d10,d11
vmla.f64 d12,d11,d11
vmls.f64 d12,d10,d10
vsub.f64 d13,d12,d11
vabs.f64 d14,d13
vmov.f64 d15,d14
vmov r7,r8,d15
""",
    "fp64": """mov r0,#0
movw r1,#0
movt r1,#0x4000
vmov d0,r0,r1
vmov r2,r3,d0
vmov.f64 d1,#1.5
vadd.f64 d2,d0,d1
vdiv.f64 d3,d2,d1
vsqrt.f64 d4,d3
vmov.f64 d5,#-2.0
vnmla.f64 d5,d4,d3
vneg.f64 d6,d5
vcmp.f64 d6,d4
vmrs r4,fpscr
vcvt.f32.f64 s17,d1
vcvtr.u32.f64 s18,d3
vcvt.s32.f64 s19,d2
vcvt.f64.s32 d10,s18
vcvt.f32.u32 s23,s19
vcvt.f64.f32 d12,s17
vmov.f32 s5,#-2.0
vnmls.f32 s2,s3,s1
vnmul.f32 s2,s3,s1
vdiv.f32 s0,s1,s5
vsqrt.f32 s1,s5
vcmpe.f32 s1,#0
vmrs r5,fpscr
vmov r6,r7,d12
adr r0,1f
add r0,r0,#1
bx r0
.thumb
1: vmov.f64 d15,#4.0
vsqrt.f64 d14,d15
vmov r8,r9,d14
nop""",
    "v7_fpscr": """movw r0,#0x15
movt r0,#0x01c0
vmsr fpscr,r0
vmrs r1,fpscr
mov r0,#0
vmsr fpscr,r0
vmrs r2,fpscr
""",
    "peak": ".rept 136\n" + "".join(f"add r{i},r{i},#{i+1}\n" for i in range(8)) + ".endr",
    "chain": ".rept 256\nadd r0,r0,#1\n.endr",
    # The multiply holds the head while the younger ALUs wait for r7.
    # Four ALUs, a second multiply and the head load can then fire together.
    "ports": "mov r1,#7\nmov r2,#11\n.rept 16\nmul r0,r1,r2\nldr r6,[sp,#-4]\nadd r7,r0,#1\nadd r8,r7,#2\nadd r9,r7,#3\nadd r10,r7,#4\nadd r11,r7,#5\nmul r5,r7,r2\nadd r1,r1,#2\n.endr",
    "fanout": "mov r1,#7\nmov r2,#11\n.rept 32\nmuls r0,r1,r2\nadd r3,r0,#1\nadd r4,r0,#2\nmul r5,r0,r2\nbeq 1f\nadd r1,r1,#1\n1: nop\n.endr",
    "pattern": "mov r0,#96\n1: tst r0,#1\nbeq 2f\nadd r2,r2,#1\n2: add r3,r3,#1\nsubs r0,r0,#1\nbne 1b",
    "branch": "mov r0,#96\n1: add r1,r1,r0\neor r2,r2,r1\nsubs r0,r0,#1\nbne 1b",
    "memory": "sub r3,sp,#64\nmov r2,#43\n.rept 24\nstr r2,[r3]\nldr r4,[r3]\nadd r2,r4,#7\nstrb r2,[r3,#1]\nldrh r5,[r3]\n.endr",
    "multiply": "mov r1,#3\nmov r2,#17\n.rept 32\nmul r3,r1,r2\nadd r7,r7,#1\nadd r8,r8,#3\neor r1,r3,r8\n.endr",
    "thumb": "adr r0,1f\nadd r0,r0,#1\nbx r0\n.thumb\n1: movs r2,#24\n2: adds r3,#1\neor.w r4,r4,r3\nsubs r2,#1\nbne 2b\nnop",
    "fill": "sub r0,sp,#128\n.rept 192\nldr r4,[r0]\n.endr\nadd r5,r4,#9",
    "page": "b 1f\n.org 4088\n1: add r0,r0,#1\nadd r1,r1,#2\nadd r2,r2,#3\nadd r3,r3,#4",
    "line": "b 1f\nnop\n1: add r0,r0,#1\nadd r1,r0,#2\nadd r0,r1,#3\nadd r3,r0,#4",
    "slot4": "add r0,r0,#1\nadd r1,r1,#2\nadd r2,r2,#3\nb 1f\nmov r0,#0\n1: nop",
    "mixed": "mov r0,#4\nadds r1,r0,#1\ncmp r1,#5\naddeq r2,r1,#1\nadd r3,r2,#2\nadd r3,r3,#4\nmov r4,r3\nb 1f\nmov r4,#0\n1: nop",
    "switch": "adr r0,1f\nadd r0,r0,#1\nadr r1,2f\nbx r0\n.thumb\n1: adds r2,#1\nbx r1\n.arm\n2: mov r3,#3\nmov r4,#4\nmov r5,#5\nmov r6,#6",
    "c_arm": "mov r0,#37\nmov r1,#64\nbl mix",
    "c_thumb": "mov r0,#37\nmov r1,#64\nblx mix",
    "patch": "adr r0,1f\nmovw r1,#0x402a\nmovt r1,#0xe3a0\nstr r1,[r0]\ndsb sy\nisb sy\nb 1f\nnop\n1: mov r4,#1",
    "v7_rename": """mov r1,#9
mov r2,#3
cmp r1,r2
moveq r1,#7
addne r2,r1,#4
addeq r2,r1,#5
add r3,r1,r2
sub r4,sp,#64
str r3,[r4],#4
add r5,r3,#1
ldr r6,[r4,#-4]!
add r7,r5,r6
sub r8,sp,r4
""",
    "v7_fmac": """mov r0,#0x40000000
vmov s0,r0
vmov s1,r0
vmov s2,r0
vmla.f32 s2,s0,s1
vmul.f32 s3,s2,s1
vmls.f32 s3,s0,s1
vadd.f32 s4,s2,s3
vsub.f32 s5,s4,s1
vmov r1,s5
""",
    "v7_order": """dmb ish
dsb ish
dmb ishst
dsb sy
isb sy
""",
    "v7_pair": """sub r4,sp,#64
mov r2,#17
mov r3,#34
strd r2,r3,[r4]
mov r2,#0
mov r3,#0
ldrd r2,r3,[r4],#8
strd r2,r3,[r4,#8]!
ldrd r6,r7,[r4]
""",
    "v7_stack": """mov r0,#0x40000000
vmsr fpexc,r0
vmrs r2,fpexc
movw r0,#0
movt r0,#0xbf80
vmov s0,r0
vabs.f32 s1,s0
vpush {s0-s1}
mov r1,sp
vpop {s2-s3}
vmov r3,s2
vmov r4,s3
vmsr fpscr,r2
vmrs r5,fpscr
""",
    "v7_excl": """sub r4,sp,#64
mvn r0,#0
str r0,[r4]
mov r0,#42
ldrexb r2,[r4]
strexb r2,r0,[r4]
ldr r3,[r4]
add r4,r4,#2
ldrexh r5,[r4]
strexh r6,r0,[r4]
ldr r7,[r4,#-2]
""",
    "v7_mac": """mov r0,#7
mvn r1,#0
mov r2,#13
mls r3,r0,r1,r2
umlal r2,r3,r0,r1
smlal r2,r3,r0,r1
rev16 r4,r2
rbit r5,r3
revsh r6,r2
""",
    "v7_it": """adr r1,1f
add r1,r1,#1
mov r0,#2
blx r1
b 2f
.thumb
1: subs r2,r0,#1
it eq
bxeq lr
adds r2,#3
bx lr
.align 2
.arm
2: nop
""",
    "v7_ext": """movw r0,#0x80ff
movt r0,#0x81fe
uxth r1,r0
sxth r2,r0,ror #8
uxth r3,r0,ror #16
sxth r4,r0,ror #24
uxtb r5,r0,ror #8
sxtb r6,r0,ror #16
cmp r1,r1
uxthne r1,r6
sxtheq r7,r0
""",
    "v7_dsp": """movw r0,#0x8000
movt r0,#0x7fff
movw r1,#0x8000
movt r1,#0xffff
smulbb r2,r0,r1
smulbt r3,r0,r1
smultb r4,r0,r1
smultt r5,r0,r1
smlabt r6,r0,r1,r3
smlatb r7,r0,r1,r6
smlatt r8,r0,r1,r7
cmp r2,r2
smlabbne r9,r0,r1,r2
smlabb r9,r0,r1,r2
uxth r10,r9
smlabb r11,r0,r1,r4
""",
    "vfp": "mov r0,#0x3f800000\nvmov s0,r0\nvmov s1,r0\n.rept 24\nvadd.f32 s1,s1,s0\nvmov r2,s1\n.endr",
}

if os.getenv("LEG_RANDOM") == "1":
    from random_stream import streams
    cases.update(streams())


def golden():
    Path("vec.hex").write_text("00000000\n")
    manifest = {}
    for name, body in cases.items():
        Path("test.S").write_text(".syntax unified\n.arm\n.global _start\n_start:\n"+body+"\nhalt: b halt\n")
        objects=[]
        if name.startswith("c_"):
            mode="-mthumb" if name=="c_thumb" else "-marm"
            run("arm-none-eabi-gcc","-mcpu=cortex-a9",mode,"-O2","-ffreestanding",
                "-c","../mix.c","-o","mix.o")
            objects.append("mix.o")
        run("arm-none-eabi-gcc","-nostdlib","-mcpu=cortex-a9","-mfpu=vfpv3-d16",
            "-Wl,-Ttext=0x40000000","test.S",*objects,"-o",name+".elf")
        run("arm-none-eabi-objcopy","-O","binary",name+".elf","test.bin")
        binary = Path("test.bin").read_bytes()
        with open(name+".hex","w") as f:
            for word, in struct.iter_unpack("<I",binary+b"\0"*(-len(binary)%4)):
                print("%08x"%word,file=f)
        nm = subprocess.check_output(["arm-none-eabi-nm",name+".elf"],text=True)
        halt = int(re.search(r"^(\w+) [tT] halt$",nm,re.M)[1],16)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1",0))
            port = sock.getsockname()[1]
        trace = qemu_rsp.collect("max9",name+".elf",halt,name+".gold",port,log_dir=".")
        if trace[-1]["r"][15]!=halt or len(trace)<2:
            raise RuntimeError("QEMU did not reach halt: "+name)
        manifest[name] = halt
        print("QEMU",name,len(trace)-1,flush=True)
    Path("manifest.json").write_text(json.dumps(manifest))

def simulate(core):
    manifest = json.loads(Path("manifest.json").read_text())
    with open("cases.txt","w") as f:
        for name,halt in manifest.items():
            if (core=="base" and not name.startswith(("v7_", "rand_", "carry_loop", "thumb", "fp64"))) or (core=="plus" and name.startswith("fp64")):
                continue
            if core=="plus":
                print(name,end=" ",file=f)
            args=[name+".hex vec.hex",core+"_"+name+".rtl",hex(halt)[2:],4096]
            if core=="plus":
                print(*args,file=f)
            else:
                print(*args,0,file=f)
                if name=="memory":
                    for delay in [10,30,60,-1]:
                        args[1]=core+"_memory_"+str(delay)+".rtl"
                        print(*args,delay,file=f)
    if os.getenv("LEG_SIM")=="verilator":
        bench="tb_plus" if core=="plus" else "tb_performance"
        with open(core+".log","w") as log:
            result=subprocess.run(["obj_"+core+"/V"+bench],stdout=log,stderr=subprocess.STDOUT)
        print(Path(core+".log").read_text()[-2400:])
        result.check_returncode()
        return
    run("xsim",core,"-runall")
    shutil.copyfile("xsim.log",core+".log")

if __name__=="__main__":
    os.chdir(build)
    for stage in sys.argv[1:] or ["golden","base","performance","plus","ultra","check"]:
        if stage=="golden":
            golden()
        elif stage=="check":
            import compare
            compare.check(cases, os.getenv("LEG_CORE"))
        else:
            if stage in ("plus","performance","ultra","base"):
                compile_rtl(stage)
            simulate(stage.removeprefix("sim-"))
