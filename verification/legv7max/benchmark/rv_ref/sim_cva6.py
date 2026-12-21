"""Compile and run CVA6 (cv32a60x / profile_perf32_obi) on Verilator or XSIM with the pinned CoreMark ELF."""
import argparse
import os
import re
import shutil
import struct
import subprocess
from pathlib import Path


def parse_flist(flist_path: Path, env: dict) -> tuple[list[str], list[str]]:
    incdirs: list[str] = []
    files: list[str] = []
    for raw in flist_path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if not line or line.startswith("//") or line.startswith("#"):
            continue
        for k, v in env.items():
            line = line.replace("${" + k + "}", v)
        if line.startswith("+incdir+"):
            incdirs.append(line[len("+incdir+"):])
        elif line.startswith("-F "):
            sub_inc, sub_files = parse_flist(Path(line[3:].strip()), env)
            incdirs.extend(sub_inc)
            files.extend(sub_files)
        else:
            files.append(line)
    return incdirs, files


def run_tool(exe: str, *args: str) -> None:
    prog = shutil.which(exe)
    if not prog:
        raise SystemExit(f"Missing from PATH: {exe}")
    subprocess.run([prog, *args], check=True)


def elf_to_hex(objcopy: str, elf: Path, hex_out: Path) -> None:
    bin_path = hex_out.with_suffix(".bin")
    run_tool(objcopy, "-O", "binary", str(elf), str(bin_path))
    data = bin_path.read_bytes()
    pad = data + b"\x00" * (-len(data) % 4)
    with hex_out.open("w", encoding="utf-8") as f:
        for (word,) in struct.iter_unpack("<I", pad):
            f.write(f"{word:08x}\n")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("cva6_dir", type=Path, help="External checkout of openhwgroup/cva6")
    ap.add_argument("work_dir", type=Path, help="Build/simulation directory outside IP repo")
    ap.add_argument("--target", default="profile_perf32_obi")
    ap.add_argument("--sim", choices=("xsim", "verilator"), default="xsim")
    ap.add_argument("--elf", action="append", required=True, help="CoreMark ELF image(s) to run")
    ap.add_argument("--objcopy", default="riscv64-unknown-elf-objcopy")
    ap.add_argument("--reuse", action="store_true")
    args = ap.parse_args()

    here = Path(__file__).resolve().parent
    cva6 = args.cva6_dir.resolve()
    work = args.work_dir.resolve()
    work.mkdir(parents=True, exist_ok=True)
    env = {
        "CVA6_REPO_DIR": cva6.as_posix(),
        "HPDCACHE_DIR": (cva6 / "core/cache_subsystem/hpdcache").as_posix(),
        "TARGET_CFG": args.target,
    }

    incdirs, files = parse_flist(cva6 / "core/Flist.cva6", env)
    v_files = [f for f in files if f.endswith(".v")]
    sv_files = [f for f in files if f.endswith(".sv")] + [(here / "tb_cva6_obi.sv").as_posix()]

    snap = f"cva6_{args.target}"
    os.chdir(work)
    if args.sim == "verilator":
        obj_dir = work / f"obj_{args.target}"
        exe = obj_dir / "Vtb_cva6_obi"
        if not args.reuse or not exe.exists():
            all_files = v_files + sv_files
            (work / "verilator_files.f").write_text("\n".join(all_files) + "\n", encoding="utf-8")
            verilator = shutil.which("verilator-cli") or "verilator"
            inc_flags = [f"-I{d}" for d in incdirs]
            run_tool(
                verilator, "--binary", "--timing", "-j", "4",
                "-Wno-fatal", "-Wno-lint", "-Wno-BLKANDNBLK", "-Wno-UNOPTFLAT",
                "-Wno-WIDTH", "-Wno-PINMISSING", "-Wno-MULTIDRIVEN", "-Wno-INITIALDLY",
                "-DVERILATOR", "-DXSIM",
                "--Mdir", str(obj_dir), "--top-module", "tb_cva6_obi",
                *inc_flags, "-f", "verilator_files.f",
            )
        for elf_s in args.elf:
            elf = Path(elf_s).resolve()
            hx = work / (elf.stem + ".hex")
            elf_to_hex(args.objcopy, elf, hx)
            if hx != work / "rv32im.hex":
                shutil.copyfile(hx, work / "rv32im.hex")
            res = subprocess.run([str(exe)], capture_output=True, text=True, check=True)
            log = res.stdout + "\n" + res.stderr
            print(log)
            m = re.search(r"CVA6 COREMARK PASS cycles=(\d+) inst=(\d+)", log)
            if not m:
                raise RuntimeError(f"CVA6 CoreMark failed for {elf.name}")
            cyc, inst = int(m.group(1)), int(m.group(2))
            print(f"CVA6 ({args.target}) {elf.stem}: PASS 5/5 CRC! cycles={cyc} inst={inst} IPC={inst/cyc:.3f} CM/MHz={1e6/cyc:.3f}")
        return

    if not args.reuse:
        inc_args = ["-d", "XSIM", "-d", "VERILATOR"] + [x for d in incdirs for x in ("-i", d)]
        if v_files:
            (work / "v_files.f").write_text("\n".join(v_files) + "\n", encoding="utf-8")
            run_tool("xvlog", *inc_args, "-f", "v_files.f")
        (work / "sv_files.f").write_text("\n".join(sv_files) + "\n", encoding="utf-8")
        run_tool("xvlog", "-sv", *inc_args, "-f", "sv_files.f")
        run_tool("xelab", "tb_cva6_obi", "-s", snap)

    for elf_s in args.elf:
        elf = Path(elf_s).resolve()
        hx = work / (elf.stem + ".hex")
        elf_to_hex(args.objcopy, elf, hx)
        if hx != work / "rv32im.hex":
            shutil.copyfile(hx, work / "rv32im.hex")
        run_tool("xsim", snap, "-runall")
        log = Path("xsim.log").read_text(errors="replace")
        m = re.search(r"CVA6 COREMARK PASS cycles=(\d+) inst=(\d+)", log)
        if not m:
            raise RuntimeError(f"CVA6 CoreMark failed for {elf.name}")
        cyc, inst = int(m.group(1)), int(m.group(2))
        print(f"CVA6 ({args.target}) {elf.stem}: PASS 5/5 CRC! cycles={cyc} inst={inst} IPC={inst/cyc:.3f} CM/MHz={1e6/cyc:.3f}")


if __name__ == "__main__":
    main()
