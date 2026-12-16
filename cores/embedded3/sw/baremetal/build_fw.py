#!/usr/bin/env python3
"""
Project: Leg RISC ISA Open Source Project — Leg v7
Release: Leg2026-1
File:    sw/build_fw.py

Firmware Build & Verification Script for Embedded3 (Legv7Embedded).
Prioritizes invoking sibling '../legv7-isa/tools/legv7_asm.py' to re-assemble
'test_embedded3.s' with Patent Epoch 2026 enforcement, and validates the
resulting 512-word '$readmemh' ROM image ('embedded3_rom.hex').
"""

import argparse
import hashlib
import os
import subprocess
import sys
from pathlib import Path

SW_DIR = Path(__file__).resolve().parent
REPO_ROOT = SW_DIR.parent
SRC_ASM = SW_DIR / "test_embedded3.s"
OUT_HEX = SW_DIR / "embedded3_rom.hex"
EXPECTED_WORDS = 512


def find_assembler() -> Path | None:
    candidates = []
    if os.environ.get("LEGV7_ASM"):
        candidates.append(Path(os.environ["LEGV7_ASM"]))
    # Priority 1: Sibling legv7-isa repository
    candidates.append(REPO_ROOT.parent / "legv7-isa" / "tools" / "legv7_asm.py")
    for cand in candidates:
        if cand.is_file():
            return cand.resolve()
    return None


def verify_hex_image(hex_path: Path) -> str:
    if not hex_path.is_file():
        raise FileNotFoundError(f"Missing firmware image: {hex_path}")
    lines = [ln.strip().lower() for ln in hex_path.read_text(encoding="utf-8").splitlines() if ln.strip()]
    if len(lines) != EXPECTED_WORDS:
        raise ValueError(f"Expected {EXPECTED_WORDS} 32-bit words in {hex_path.name}, got {len(lines)}")
    for idx, word in enumerate(lines):
        if len(word) != 8 or any(c not in "0123456789abcdef" for c in word):
            raise ValueError(f"Malformed 32-bit hex word at line {idx + 1}: '{word}'")
    # Verify architectural T32 VTOR header: [0]=Initial MSP 0x000007C0, [1]=Reset_Handler|1 (0x00000051)
    if lines[0] != "000007c0":
        raise ValueError(f"Unexpected Initial MSP vector[0]: {lines[0]} (expected 000007c0)")
    if (int(lines[1], 16) & 1) != 1:
        raise ValueError(f"Reset vector[1] ({lines[1]}) must have T-bit (LSB=1) set for Legv7Embedded!")
    if "f001fb20" not in lines:
        raise ValueError("Expected quarantined SMLAD test encoding (f001fb20) in firmware image")
    digest = hashlib.sha256("\n".join(lines).encode("utf-8")).hexdigest()
    return digest


def main() -> int:
    ap = argparse.ArgumentParser(description="Build and verify Embedded3 firmware image")
    ap.add_argument("--epoch", type=int, default=2026, help="Patent compliance epoch (default: 2026)")
    ap.add_argument("--check-only", action="store_true", help="Verify precompiled hex without re-assembling")
    args = ap.parse_args()

    asm_tool = None if args.check_only else find_assembler()
    if asm_tool is not None:
        print(f"[build_fw] Using Leg v7 assembler: {asm_tool}")
        tmp_hex = SW_DIR / "embedded3_rom.rebuilt.hex"
        cmd = [
            sys.executable,
            str(asm_tool),
            str(SRC_ASM),
            "--profile", "embedded",
            "--epoch", str(args.epoch),
            "--words", str(EXPECTED_WORDS),
            "-o", str(tmp_hex),
        ]
        subprocess.run(cmd, check=True)
        if OUT_HEX.is_file():
            old_words = [ln.strip().lower() for ln in OUT_HEX.read_text(encoding="utf-8").splitlines() if ln.strip()]
            new_words = [ln.strip().lower() for ln in tmp_hex.read_text(encoding="utf-8").splitlines() if ln.strip()]
            if old_words == new_words:
                print("[build_fw] Re-assembled ROM matches precompiled embedded3_rom.hex 100% word-for-word.")
            else:
                print("[build_fw] Updating embedded3_rom.hex with newly assembled image.")
        tmp_hex.replace(OUT_HEX)
    else:
        print("[build_fw] '../legv7-isa/tools/legv7_asm.py' not found (or --check-only); validating precompiled HEX.")

    digest = verify_hex_image(OUT_HEX)
    print(f"[PASS] {OUT_HEX.name}: {EXPECTED_WORDS} words verified | normalized-SHA256 = {digest}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
