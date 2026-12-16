#!/usr/bin/env python3
"""
mkhex.py
Pure-Python ELF32 PT_LOAD Physical Address Loader -> Vivado $readmemh Hex Image
Maps ELF PT_LOAD segments placed in Zynq PS DDR3 [0x1000_0000 .. 0x13FF_FFFF]
into a compact 32-bit word @address hex file for tb_max9_zynq_linux.sv.
"""
import struct
import sys
from pathlib import Path

DDR_BASE = 0x10000000
DDR_SIZE = 4 * 1024 * 1024  # 4MB active simulation slice


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("Usage: mkhex.py <input.elf> <output.hex>")

    elf_data = Path(sys.argv[1]).read_bytes()
    if elf_data[:4] != b"\x7fELF" or elf_data[4] != 1 or elf_data[5] != 1:
        raise SystemExit("Not a 32-bit little-endian ELF!")

    e_phoff, e_phentsize, e_phnum = struct.unpack_from("<I10xHH", elf_data, 28)

    lines: list[str] = []
    for idx in range(e_phnum):
        off = e_phoff + idx * e_phentsize
        p_type, p_offset, p_vaddr, p_paddr, p_filesz, p_memsz = struct.unpack_from("<6I", elf_data, off)
        if p_type != 1 or p_filesz == 0:  # PT_LOAD == 1
            continue
        if not (DDR_BASE <= p_paddr < DDR_BASE + DDR_SIZE):
            raise SystemExit(f"PT_LOAD p_paddr 0x{p_paddr:08x} outside DDR slice!")

        seg = bytearray(elf_data[p_offset : p_offset + p_filesz])
        while len(seg) % 4 != 0:
            seg.append(0)

        word_addr = (p_paddr - DDR_BASE) // 4
        lines.append(f"@{word_addr:06x}")
        for w_off in range(0, len(seg), 4):
            (word,) = struct.unpack_from("<I", seg, w_off)
            lines.append(f"{word:08x}")
        print(
            f"[mkhex] Loaded PT_LOAD #{idx}: VMA=0x{p_vaddr:08x} -> LMA/PA=0x{p_paddr:08x} "
            f"({p_filesz} bytes @ word 0x{word_addr:06x})"
        )

    Path(sys.argv[2]).write_text("\n".join(lines) + "\n", encoding="utf-8", newline="\n")


if __name__ == "__main__":
    main()
