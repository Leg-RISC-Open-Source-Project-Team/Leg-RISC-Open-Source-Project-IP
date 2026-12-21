"""Fetch exact external checkouts outside the source tree and build CoreMark images."""
import argparse
from pathlib import Path
import subprocess

pins = {
    "coremark": ("eembc/coremark", "96a71e474305e2ba177bcc5427a46f5429582bc8"),
    "cva6": ("openhwgroup/cva6", "bc70d82da186048a64b95060fb22f388895a2909"),
    "naxriscv": ("SpinalHDL/NaxRiscv", "9f452d50560d02fb391bc8039f5453c54e0911af"),
}
parser = argparse.ArgumentParser()
parser.add_argument("work", type=Path)
parser.add_argument("--cc", default="riscv64-unknown-elf-gcc")
parser.add_argument("--submodules", action="store_true")
args = parser.parse_args()
work = args.work.resolve()
here = Path(__file__).resolve().parent
if work.is_relative_to(here.parents[3]):
    raise ValueError("Choose a directory outside the IP repo")
work.mkdir(parents=True, exist_ok=True)
for name, (repo, sha) in pins.items():
    dest = work / name
    git = ["git", "-C", dest]
    if not dest.exists():
        subprocess.run(["git", "init", dest], check=True)
        subprocess.run(git+["remote", "add", "origin", "https://github.com/"+repo+".git"], check=True)
    if subprocess.run(git+["rev-parse","--verify","HEAD"],capture_output=True).returncode:
        subprocess.run(git+["fetch", "--depth=1", "origin", sha], check=True)
        subprocess.run(git+["checkout", "--detach", sha], check=True)
    if subprocess.check_output(git+["rev-parse","HEAD"],text=True).strip()!=sha or subprocess.check_output(
            git+["status","--porcelain","--untracked-files=no"]):
        raise RuntimeError("Unexpected revision or tracked changes in "+str(dest))
    if args.submodules:
        subprocess.run(git+["submodule","update","--init","--recursive"], check=True)

src = work / "coremark"
version = subprocess.check_output([args.cc, "-dumpfullversion"],text=True).strip()
print("GCC",version,"comparison eligible" if version.startswith("14.") else "build check only")
for isa in ("rv32im","rv32im_zba_zbb","rv32imc_zba_zbb"):
    subprocess.run([args.cc, "-march="+isa, "-mabi=ilp32", "-O2", "-ffreestanding",
        "-nostdlib", "-Wl,--build-id=none", "-DITERATIONS=1", "-DPERFORMANCE_RUN=1", "-I"+str(here.parent),
        "-I"+str(src), "-T"+str(here.parent/"link.ld"), here/"start.S",
        *(src/("core_"+name+".c") for name in ("main","util","list_join","state","matrix")),
        here.parent/"port.c", "-lgcc", "-o", work/(isa+".elf")], check=True)
