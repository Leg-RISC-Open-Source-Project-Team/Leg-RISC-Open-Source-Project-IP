"""Deterministic A32 and Thumb-2 streams for run.py (LEG_RANDOM=1)."""
from random import Random


def streams():
    # The same decoded MOVS must preserve alternating carry values.
    yield "carry_loop", """mov r0,#32
1: lsrs r1,r0,#1
movs r2,#7
adc r3,r3,#0
movs r4,#0x80000000
adc r5,r5,#0
subs r0,r0,#1
bne 1b
adr r0,2f
add r0,r0,#1
bx r0
.thumb
2: movs r0,#32
3: lsrs r1,r0,#1
movs.w r2,#7
adc.w r3,r3,r1
movs.w r4,#0x80000000
adc.w r5,r5,r1
subs r0,#1
bne 3b
nop"""
    for thumb in (False, True):
        for seed in range(8):
            rng = Random(0x26A0 + seed)
            code = ["mov r12,#0x40000000", "add r12,r12,#0x20000"]
            if thumb:
                code += ["adr r0,1f", "add r0,r0,#1", "bx r0", ".thumb", "1:"]
            code += [f"movw r{i},#{rng.randrange(65536)}" for i in range(12)]
            suffix = ".w" if thumb else ""
            for _ in range(3072):
                d, a, b = (rng.randrange(12) for _ in range(3))
                op = rng.choice("add adds sub subs and orr eor bic cmp str ldr strb ldrb strh ldrh".split())
                if op.startswith(("ldr", "str")):
                    size = {"b": 1, "h": 2}.get(op[-1], 4)
                    args = f"r{d},[r12,#{size*rng.randrange(128//size)}]"
                elif op == "cmp":
                    args = f"r{a},r{b}"
                else:
                    args = f"r{d},r{a},r{b}"
                code.append(op + suffix + " " + args)
            yield f"rand_{'t32' if thumb else 'a32'}_{seed}", "\n".join(code)
