"""Exact rational reference, with integer square-root midpoint tests."""
from fractions import Fraction
from math import isqrt
from random import Random
from pathlib import Path
import os
import subprocess
from run import build, root, run, verilate

rng = Random(0x26F0)


def fmt(dp):
    return (52, 1023) if dp else (23, 127)


def power(e):
    return Fraction(1 << max(e, 0), 1 << max(-e, 0))


def value(bits, dp, fz=False):
    f, bias = fmt(dp)
    sign = -1 if bits >> (63 if dp else 31) else 1
    field = (bits >> f) & (2*bias+1)
    mant = bits % (1 << f)
    if field:
        mant += 1 << f
    elif fz:
        mant = 0
    return sign * mant * power(max(field, 1)-bias-f)


def quantize(x, dp, mode, fz, sqrt=False, negative_zero=False):
    f, bias = fmt(dp)
    sign = x < 0 or (not x and negative_zero)
    prefix = int(sign) << (63 if dp else 31)
    if not x:
        return prefix, 0
    x = abs(x)
    e = x.numerator.bit_length() - x.denominator.bit_length()
    e -= x < power(e)
    if sqrt:
        e //= 2
    tiny = e < 1-bias
    if tiny and fz:
        return prefix, 8
    unit = power(max(e, 1-bias)-f)
    y = x / (unit**2 if sqrt else unit)
    q = isqrt(int(y)) if sqrt else int(y)
    exact = y == (q*q if sqrt else q)
    midpoint = Fraction(2*q+1, 2)
    if sqrt:
        midpoint **= 2
    if not exact and ((mode == 0 and (y > midpoint or (y == midpoint and q % 2))) or
                      mode == (2 if sign else 1)):
        q += 1
    payload = (max(0, e+bias-1) << f) + q
    inf = (2*bias+1) << f
    if payload >= inf:
        return prefix + inf - int(mode == 3 or mode == (1 if sign else 2)), 20
    return prefix + payload, (0 if exact else 16 + 8*tiny)


def vectors():
    for dp in (0, 1):
        f, bias = fmt(dp)
        width = 64 if dp else 32
        sign = 1 << (width-1)
        inf = (2*bias+1) << f
        qnan = inf + (1 << (f-1))
        one = bias << f
        for op,a,b,out,flags in [
                (2,0,inf,qnan,1),(1,inf,inf,qnan,1),(4,one,0,inf,2),
                (5,sign+one,0,qnan,1),(5,sign,0,sign,0),(0,inf+1,one,qnan+1,1),
                (4,0,0,qnan,1),(0,sign,sign,sign,0),(2,sign,one,sign,0),
                (0,qnan+3,one,qnan+3,0),(0,one,1,one,16)]:
            yield op,dp,0,a,b,0,out,flags
        yield 0,dp,1<<25,qnan+3,one,0,qnan,1<<25
        for mode in range(4):
            for i in range(3200):
                op = i % 22
                fz = i % 7 == 0
                ctrl = (mode << 22) | (int(fz) << 24) | (i % 5 if i%13 == 0 else 0)
                def operand():
                    field = rng.choice([0,1,bias,bias+1,rng.randrange(2*bias+1),2*bias])
                    return rng.randrange(2)*sign + (field << f) + rng.randrange(1,1 << f)
                a,b,c = operand(),operand(),operand()
                if op == 5:
                    a &= sign-1
                if op in (4,6,7,8,9):
                    b = one + rng.randrange(1 << f)
                if op in (6,7,8,9):
                    a = one - rng.randrange(1 << f)
                if op in (16,17):
                    a = rng.randrange(1<<32)
                x,y,z = (value(t,dp,fz) for t in (a,b,c))
                flags = 0
                if op in (10,11,12):
                    out = [a & (sign-1), a ^ sign, a][op-10]
                elif op in (13,14):
                    out = 0
                    flags = (8 if x < y else 6 if x == y else 2) << 28
                elif op >= 18:
                    u = op in (19,21)
                    n = int(x) if op>=20 or mode==3 else [round(x),-((-x)//1),x//1][mode]
                    clipped = max(0 if u else -(1<<31),min(n,(1<<(32 if u else 31))-1))
                    flags = 1 if clipped!=n else 16 if n!=x else 0
                    out = clipped & 0xffffffff
                elif op in (16,17):
                    n = a - (1<<32) if op==16 and a>>31 else a
                    out,flags = quantize(Fraction(n),dp,mode,fz)
                elif op==15:
                    out,flags = quantize(x,not dp,mode,fz,negative_zero=bool(a&sign))
                elif op in (6,7,8,9):
                    prod,first = quantize(x*y,dp,mode,fz)
                    p = value(prod,dp,fz)
                    t = (-z if op>=8 else z) + (-p if op in (7,8) else p)
                    out,flags = quantize(t,dp,mode,fz,negative_zero=mode==2)
                    flags |= first
                else:
                    t = [x+y,x-y,x*y,-x*y,x/y if y else 0,x][op]
                    nz = bool((a^b)&sign) ^ (op==3)
                    if op == 5:
                        nz = bool(a & sign)
                    if op in (0,1):
                        nz = bool(a&sign) if not x and not y and bool((a^b)&sign)==bool(op) else mode==2
                    out,flags = quantize(t,dp,mode,fz,op==5,nz)
                yield op,dp,ctrl,a,b,c,out,ctrl|flags


if __name__ == "__main__":
    work = build/"vfp"
    work.mkdir(exist_ok=True)
    os.chdir(work)
    with open("vectors.hex","w") as f:
        for row in vectors():
            print(*(format(n,"x") for n in row),file=f)
    sources = [str(root.parents[1]/"common/legv7/leg_vfp_fpu.sv"),str(root/"tb_leg_vfp_fpu.sv")]
    if os.getenv("LEG_SIM") == "verilator":
        verilate(sources, "tb_leg_vfp_fpu", "vfp")
        log = subprocess.check_output(["obj_vfp/Vtb_leg_vfp_fpu"],text=True)
        print(log)
    else:
        run("xvlog","-sv",*sources)
        run("xelab","tb_leg_vfp_fpu","-s","vfp")
        run("xsim","vfp","-runall")
        log = Path("xsim.log").read_text(errors="replace")
    if "VFP PASS 25624" not in log or "Fatal:" in log or "ERROR:" in log:
        raise RuntimeError("FPU verification failed")
