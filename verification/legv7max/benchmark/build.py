"""Build an unmodified EEMBC CoreMark workload from a supplied checkout."""
import hashlib
from pathlib import Path
import struct
import subprocess
import sys

here = Path(__file__).resolve().parent
src = Path(sys.argv[1]).resolve()
out = here.parent / "build"
out.mkdir(exist_ok=True)
cc = "arm-none-eabi-gcc"
sources = ["core_main.c","core_util.c","core_list_join.c","core_state.c","core_matrix.c"]
flags = ["-march=armv7-a","-mtune=cortex-a9","-marm","-mfloat-abi=soft","-O2","-ffreestanding",
         "-mno-unaligned-access","-nostdlib","-DITERATIONS=1","-DPERFORMANCE_RUN=1",
         "-I"+str(here),"-I"+str(src),"-T"+str(here/"link.ld")]
subprocess.run([cc,*flags,here/"start.S",*(src/f for f in sources),here/"port.c",
                "-lgcc","-o","cm.elf"],cwd=out,check=True)
subprocess.run(["arm-none-eabi-objcopy","-O","binary","cm.elf","cm.bin"],cwd=out,check=True)
data = (out/"cm.bin").read_bytes()
print("CoreMark image SHA256",hashlib.sha256(data).hexdigest())
with (out/"cm.hex").open("w") as f:
    for word, in struct.iter_unpack("<I",data+b"\0"*(-len(data)%4)):
        print("%08x"%word,file=f)
