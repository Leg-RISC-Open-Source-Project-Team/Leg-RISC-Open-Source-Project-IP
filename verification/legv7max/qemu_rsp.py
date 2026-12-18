#!/usr/bin/env python3
"""
qemu_rsp_golden.py -- zero-dependency GDB-RSP client that single-steps official QEMU
(qemu-system-arm) and records the architectural state after every retired instruction.

Profiles
  m3   : -machine lm3s6965evb -cpu cortex-m3 -kernel <elf>       (Flash 0x0, SRAM 0x2000_0000)
  rt4  : -machine none -cpu cortex-r5 -m 1100M  + loader(elf)     (RAM 0x0.., code 0x4000_0000)
  max9 : -machine none -cpu cortex-a9 -m 1100M  + loader(elf)     (+ VFP enabled via CPACR/FPEXC trampoline)

Record per step (JSON line):
  {"step", "exec_pc", "r":[16], "psr", ["msp","psp","primask","control"] | ["s":[16], "fpscr"]}
"""
import json
import os
import socket
import struct
import subprocess
import sys
import time
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
QEMU = "qemu-system-arm"


class Rsp:
    def __init__(self, port, timeout=15.0):
        dl = time.time() + timeout
        err = None
        while time.time() < dl:
            try:
                s = socket.create_connection(("127.0.0.1", port), timeout=10)
                s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                self.s = s
                break
            except OSError as e:
                err = e
                time.sleep(0.1)
        else:
            raise ConnectionError(f"cannot connect gdbstub :{port}: {err}")
        self.buf = bytearray()
        self.regs = {}      # name -> (num, bits)
        self.noack = False

    def _recv_pkt(self):
        while True:
            i = self.buf.find(b"$")
            if i >= 0:
                j = self.buf.find(b"#", i)
                if j >= 0 and len(self.buf) >= j + 3:
                    body = bytes(self.buf[i + 1:j])
                    del self.buf[:j + 3]
                    if not self.noack:
                        self.s.sendall(b"+")
                    return body
            ch = self.s.recv(65536)
            if not ch:
                raise EOFError("gdbstub closed")
            self.buf.extend(ch)

    def cmd(self, p, binary=False):
        b = p.encode("latin1")
        self.s.sendall(b"$" + b + b"#%02x" % (sum(b) & 0xFF))
        body = self._recv_pkt()
        if binary:
            return body
        txt = body.decode("latin1")
        if "*" in txt:  # run-length decode
            out, i = [], 0
            while i < len(txt):
                if i + 2 < len(txt) + 1 and i + 1 < len(txt) and txt[i + 1] == "*":
                    out.append(txt[i] * (ord(txt[i + 2]) - 29 + 1))
                    i += 3
                else:
                    out.append(txt[i])
                    i += 1
            txt = "".join(out)
        return txt

    def xfer(self, annex):
        out, off = bytearray(), 0
        while True:
            raw = self.cmd(f"qXfer:features:read:{annex}:{off:x},fff", binary=True)
            un, i = bytearray(), 0
            while i < len(raw):
                if raw[i] == 0x7D:
                    un.append(raw[i + 1] ^ 0x20)
                    i += 2
                else:
                    un.append(raw[i])
                    i += 1
            if not un or un[:1] == b"E":
                raise RuntimeError(f"qXfer {annex}: {bytes(un)!r}")
            out.extend(un[1:])
            off += len(un) - 1
            if un[:1] == b"l":
                return out.decode()

    def discover(self):
        self.cmd("qSupported:multiprocess+;xmlRegisters=arm")
        if self.cmd("QStartNoAckMode") == "OK":
            self.noack = True
        nxt = [0]

        def walk(el):
            for ch in el:
                tag = ch.tag.split("}")[-1]
                if tag == "include":
                    walk(self._xml(ch.attrib["href"]))
                elif tag == "feature":
                    walk(ch)
                elif tag == "reg":
                    n = int(ch.attrib.get("regnum", nxt[0]))
                    nxt[0] = n + 1
                    self.regs.setdefault(ch.attrib["name"].lower(), (n, int(ch.attrib["bitsize"])))
        walk(self._xml("target.xml"))

    def _xml(self, annex):
        import re as _re
        t = self.xfer(annex)
        t = _re.sub(r"<!DOCTYPE[^>]*>", "", t).replace("xi:include", "include")
        return ET.fromstring(t)

    def rd(self, name):
        n, bits = self.regs[name]
        h = self.cmd(f"p{n:x}")
        if not h or h[0] == "E" and len(h) == 3:
            raise RuntimeError(f"read {name}: {h}")
        return int.from_bytes(bytes.fromhex(h)[: bits // 8], "little")

    def wr(self, name, val):
        n, bits = self.regs[name]
        r = self.cmd(f"P{n:x}=" + (val & ((1 << bits) - 1)).to_bytes(bits // 8, "little").hex())
        if r != "OK":
            raise RuntimeError(f"write {name}: {r}")

    def g16(self):
        raw = bytes.fromhex(self.cmd("g"))
        return list(struct.unpack_from("<16I", raw, 0))

    def wmem(self, addr, data):
        for i in range(0, len(data), 1024):
            ch = data[i:i + 1024]
            r = self.cmd(f"M{addr + i:x},{len(ch):x}:{ch.hex()}")
            if r != "OK":
                raise RuntimeError(f"M {addr+i:#x}: {r}")

    def step(self):
        return self.cmd("s")

    def close(self):
        try:
            self.s.sendall(b"$k#6b")
        except OSError:
            pass
        self.s.close()


def snapshot(c, prof, step, exec_pc):
    r = c.g16()
    d = {"step": step, "exec_pc": exec_pc, "r": r}
    if prof == "m3":
        d["psr"] = c.rd("xpsr")
        for k in ("msp", "psp", "primask", "basepri", "faultmask", "control"):
            if k in c.regs:
                d[k] = c.rd(k)
    else:
        d["psr"] = c.rd("cpsr")
        if prof == "max9":
            s = []
            for k in range(16):
                v = c.rd(f"d{k}")
                s += [v & 0xFFFFFFFF, v >> 32]
            d["s"] = s
            d["fpscr"] = c.rd("fpscr")
    return d


def collect(prof, elf, halt_pc, out_path, port, max_steps=4000, init_sp=0x40020000, log_dir=None):
    if prof == "m3":
        margs = ["-machine", "lm3s6965evb", "-cpu", "cortex-m3", "-kernel", elf]
    else:
        cpu = "cortex-r5" if prof == "rt4" else "cortex-a9"
        margs = ["-machine", "none", "-cpu", cpu, "-m", "1100M",
                 "-device", f"loader,file={elf},cpu-num=0"]
    cmd = [QEMU, *margs, "-S", "-gdb", f"tcp:127.0.0.1:{port}", "-nographic",
           "-monitor", "none", "-serial", "none", "-parallel", "none"]
    lf = open(os.path.join(log_dir or os.path.dirname(out_path), f"qemu_{port}.log"), "w")
    p = subprocess.Popen(cmd, stdout=lf, stderr=subprocess.STDOUT)
    tr = []
    c = None
    try:
        c = Rsp(port)
        c.discover()
        if prof == "m3":
            # Allow deterministic software-pended NVIC/PendSV preemption while masking timers
            c.cmd("Qqemu.sstep=0x5")
        else:
            pc0 = c.rd("pc")
            if prof == "max9":
                # Enable CP10/CP11 (CPACR) + FPEXC.EN through a scratch trampoline (outside test image)
                tramp = struct.pack("<6I", 0xE3A0060F, 0xEE010F50, 0xF57FF06F, 0xE3A00101, 0xEEE80A10, 0xEAFFFFFE)
                c.wmem(0x4003F000, tramp)
                c.wr("pc", 0x4003F000)
                for _ in range(5):
                    c.step()
                c.wmem(0x4003F000, b"\x00" * len(tramp))
                c.wr("r0", 0)
                c.wr("pc", pc0)
            c.wr("sp", init_sp)
        # NZCV are architecturally UNKNOWN at reset (QEMU: Z=1, RTL: 0) -> align to 0
        psr_name = "xpsr" if prof == "m3" else "cpsr"
        c.wr(psr_name, c.rd(psr_name) & 0x0FFFFFFF)
        tr.append(snapshot(c, prof, 0, 0xFFFFFFFF))
        for i in range(1, max_steps + 1):
            pc = tr[-1]["r"][15]
            if (pc & ~1) == halt_pc:
                break
            c.step()
            sn = snapshot(c, prof, i, pc)
            tr.append(sn)
            if (sn["r"][15] & ~1) == (pc & ~1):   # self-loop (fault handler / hang) -> stop
                break
        if prof=="max9":
            with open(out_path+".mem","wb") as memory:
                for base,size in ((0,4096),(0x40000000,262144)):
                    for offset in range(0,size,1024):
                        block = bytes.fromhex(c.cmd(f"m{base+offset:x},400"))
                        if len(block)!=1024:
                            raise RuntimeError("short memory read")
                        memory.write(block)
    finally:
        if c:
            c.close()
        try:
            p.wait(timeout=3)
        except subprocess.TimeoutExpired:
            p.kill()
        lf.close()
    with open(out_path, "w") as f:
        for t in tr:
            f.write(json.dumps(t) + "\n")
    return tr
