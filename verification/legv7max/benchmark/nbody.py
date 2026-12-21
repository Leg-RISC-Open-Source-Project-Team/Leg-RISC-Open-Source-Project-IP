"""Hard-float VFPv3-D16 double-precision 5-body N-Body benchmark on XSIM.

Compiles with -mfpu=vfpv3-d16 -mfloat-abi=hard -fno-math-errno (zero soft-float
calls) and verifies 0-ULP bit-exact 64-bit IEEE-754 initial and final orbital
energies against Python's host IEEE-754 reference.
"""
from pathlib import Path
import math
import os
import re
import struct
import subprocess
import sys

here = Path(__file__).resolve().parent
sys.path.insert(0, str(here.parent))
from run import build, compile_rtl, run

STEPS = 500

NBODY_C = r"""
#include <stdint.h>

#define PI 3.141592653589793
#define SOLAR_MASS (4.0 * PI * PI)
#define DAYS_PER_YEAR 365.24

typedef struct {
    double x, y, z;
    double vx, vy, vz;
    double mass;
} body_t;

static body_t bodies[5] = {
    { 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, SOLAR_MASS },
    { 4.84143144246472090e+00, -1.16032004402742839e+00, -1.03622044471123109e-01,
      1.66007664274403694e-03 * DAYS_PER_YEAR,  7.69901118419740425e-03 * DAYS_PER_YEAR,
     -6.90460016972063023e-05 * DAYS_PER_YEAR,  9.54791938424326609e-04 * SOLAR_MASS },
    { 8.34336671824457987e+00,  4.12479856412430479e+00, -4.03523417114321381e-01,
     -2.76742510726862411e-03 * DAYS_PER_YEAR,  4.99852801234917238e-03 * DAYS_PER_YEAR,
      2.30417297573763929e-05 * DAYS_PER_YEAR,  2.85885980666130812e-04 * SOLAR_MASS },
    { 1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01,
      2.96460137564761618e-03 * DAYS_PER_YEAR,  2.37847173959480950e-03 * DAYS_PER_YEAR,
     -2.96589568540237556e-05 * DAYS_PER_YEAR,  4.36624404335156298e-05 * SOLAR_MASS },
    { 1.53796971148509165e+01, -2.59193146099879641e+01,  1.79258772950371181e-01,
      2.68067772490389322e-03 * DAYS_PER_YEAR,  1.62824170038242295e-03 * DAYS_PER_YEAR,
     -9.51592254519715870e-05 * DAYS_PER_YEAR,  5.15138902046611451e-05 * SOLAR_MASS }
};

static inline double vfp_sqrt(double x) {
    double r;
    __asm__("vsqrt.f64 %P0, %P1" : "=w"(r) : "w"(x));
    return r;
}

static inline uint32_t read_fpscr(void) {
    uint32_t v;
    __asm__ volatile("vmrs %0, fpscr" : "=r"(v));
    return v;
}

static void offset_momentum(void) {
    double px = 0.0, py = 0.0, pz = 0.0;
    for (int i = 0; i < 5; i++) {
        px += bodies[i].vx * bodies[i].mass;
        py += bodies[i].vy * bodies[i].mass;
        pz += bodies[i].vz * bodies[i].mass;
    }
    bodies[0].vx = -px / SOLAR_MASS;
    bodies[0].vy = -py / SOLAR_MASS;
    bodies[0].vz = -pz / SOLAR_MASS;
}

static double energy(void) {
    double e = 0.0;
    for (int i = 0; i < 5; i++) {
        body_t *b = &bodies[i];
        e += 0.5 * b->mass * (b->vx * b->vx + b->vy * b->vy + b->vz * b->vz);
        for (int j = i + 1; j < 5; j++) {
            body_t *b2 = &bodies[j];
            double dx = b->x - b2->x;
            double dy = b->y - b2->y;
            double dz = b->z - b2->z;
            double dist = vfp_sqrt(dx * dx + dy * dy + dz * dz);
            e -= (b->mass * b2->mass) / dist;
        }
    }
    return e;
}

static void advance(double dt) {
    for (int i = 0; i < 5; i++) {
        body_t *b = &bodies[i];
        for (int j = i + 1; j < 5; j++) {
            body_t *b2 = &bodies[j];
            double dx = b->x - b2->x;
            double dy = b->y - b2->y;
            double dz = b->z - b2->z;
            double d2 = dx * dx + dy * dy + dz * dz;
            double dist = vfp_sqrt(d2);
            double mag = dt / (d2 * dist);
            b->vx  -= dx * b2->mass * mag;
            b->vy  -= dy * b2->mass * mag;
            b->vz  -= dz * b2->mass * mag;
            b2->vx += dx * b->mass * mag;
            b2->vy += dy * b->mass * mag;
            b2->vz += dz * b->mass * mag;
        }
    }
    for (int i = 0; i < 5; i++) {
        bodies[i].x += dt * bodies[i].vx;
        bodies[i].y += dt * bodies[i].vy;
        bodies[i].z += dt * bodies[i].vz;
    }
}

int main(void) {
    volatile uint32_t *mail = (volatile uint32_t *)0x4003ff00;
    union { double d; uint32_t w[2]; } u0, u1;
    offset_momentum();
    u0.d = energy();
    mail[0] = 1;
    for (int k = 0; k < NBODY_STEPS; k++) {
        advance(0.01);
    }
    u1.d = energy();
    mail[0] = 2;
    mail[1] = u0.w[0];
    mail[2] = u0.w[1];
    mail[3] = u1.w[0];
    mail[4] = u1.w[1];
    mail[5] = read_fpscr();
    mail[6] = NBODY_STEPS;
    mail[0] = 3;
    for (;;) {}
}
"""


def reference_energy(steps):
    pi = 3.141592653589793
    sm = 4.0 * pi * pi
    dpy = 365.24
    b = [
        [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, sm],
        [4.84143144246472090e+00, -1.16032004402742839e+00, -1.03622044471123109e-01,
         1.66007664274403694e-03 * dpy, 7.69901118419740425e-03 * dpy,
         -6.90460016972063023e-05 * dpy, 9.54791938424326609e-04 * sm],
        [8.34336671824457987e+00, 4.12479856412430479e+00, -4.03523417114321381e-01,
         -2.76742510726862411e-03 * dpy, 4.99852801234917238e-03 * dpy,
         2.30417297573763929e-05 * dpy, 2.85885980666130812e-04 * sm],
        [1.28943695621391310e+01, -1.51111514016986312e+01, -2.23307578892655734e-01,
         2.96460137564761618e-03 * dpy, 2.37847173959480950e-03 * dpy,
         -2.96589568540237556e-05 * dpy, 4.36624404335156298e-05 * sm],
        [1.53796971148509165e+01, -2.59193146099879641e+01, 1.79258772950371181e-01,
         2.68067772490389322e-03 * dpy, 1.62824170038242295e-03 * dpy,
         -9.51592254519715870e-05 * dpy, 5.15138902046611451e-05 * sm],
    ]
    px = sum(x[3] * x[6] for x in b)
    py = sum(x[4] * x[6] for x in b)
    pz = sum(x[5] * x[6] for x in b)
    b[0][3], b[0][4], b[0][5] = -px / sm, -py / sm, -pz / sm

    def energy():
        e = 0.0
        for i in range(5):
            e += 0.5 * b[i][6] * (b[i][3] ** 2 + b[i][4] ** 2 + b[i][5] ** 2)
            for j in range(i + 1, 5):
                dx, dy, dz = b[i][0] - b[j][0], b[i][1] - b[j][1], b[i][2] - b[j][2]
                e -= (b[i][6] * b[j][6]) / math.sqrt(dx * dx + dy * dy + dz * dz)
        return e

    e0 = energy()
    dt = 0.01
    for _ in range(steps):
        for i in range(5):
            for j in range(i + 1, 5):
                dx, dy, dz = b[i][0] - b[j][0], b[i][1] - b[j][1], b[i][2] - b[j][2]
                d2 = dx * dx + dy * dy + dz * dz
                mag = dt / (d2 * math.sqrt(d2))
                b[i][3] -= dx * b[j][6] * mag
                b[i][4] -= dy * b[j][6] * mag
                b[i][5] -= dz * b[j][6] * mag
                b[j][3] += dx * b[i][6] * mag
                b[j][4] += dy * b[i][6] * mag
                b[j][5] += dz * b[i][6] * mag
        for i in range(5):
            b[i][0] += dt * b[i][3]
            b[i][1] += dt * b[i][4]
            b[i][2] += dt * b[i][5]
    e1 = energy()
    return f"{struct.unpack('<Q', struct.pack('<d', e0))[0]:016x}", f"{struct.unpack('<Q', struct.pack('<d', e1))[0]:016x}", e0, e1


def main():
    core = sys.argv[1] if len(sys.argv) > 1 else "ultra"
    if core not in ("base", "performance", "ultra"):
        raise ValueError("core must be base, performance, or ultra")
    work = build / ("nbody_" + core)
    work.mkdir(parents=True, exist_ok=True)
    os.chdir(work)
    Path("nbody.c").write_text(NBODY_C, encoding="utf-8")
    run(
        "arm-none-eabi-gcc", "-O2", "-march=armv7-a", "-marm",
        "-mfpu=vfpv3-d16", "-mfloat-abi=hard", "-fno-math-errno",
        "-ffreestanding", "-mno-unaligned-access", "-nostdlib",
        f"-DNBODY_STEPS={STEPS}",
        "-T" + str(here / "link.ld"), str(here / "start.S"), "nbody.c",
        "-o", "nbody.elf",
    )
    dis = subprocess.check_output(["arm-none-eabi-objdump", "-d", "nbody.elf"], text=True)
    if "__aeabi_d" in dis or "__aeabi_f" in dis:
        raise RuntimeError("soft-float helper leaked into hard-float nbody.elf")
    vfp_ops = len(re.findall(r"\bv(add|sub|mul|mla|mls|div|sqrt|ldr|str|push|pop|mov)\b", dis))
    run("arm-none-eabi-objcopy", "-O", "binary", "nbody.elf", "nbody.bin")
    data = Path("nbody.bin").read_bytes()
    Path("cm.hex").write_text("".join("%08x\n" % x for x, in struct.iter_unpack("<I", data + b"\0" * (-len(data) % 4))))
    compile_rtl(core, True)
    run("xsim", core + "_bench", "-testplusarg", "NBODY", "-runall")
    log = Path("xsim.log").read_text(errors="replace")
    m_e = re.search(r"NBODY ENERGY e0=([0-9a-f]{16}) e1=([0-9a-f]{16}) fpscr=([0-9a-f]{8})", log)
    m_p = re.search(r"NBODY PASS cycles=(\d+) inst=(\d+) steps=(\d+)", log)
    if not m_e or not m_p or "$finish" not in log or "Fatal:" in log or "ERROR:" in log:
        raise RuntimeError("N-Body simulation failed")
    ref_e0, ref_e1, f_e0, f_e1 = reference_energy(STEPS)
    got_e0, got_e1, fpscr = m_e.groups()
    if got_e0 != ref_e0 or got_e1 != ref_e1:
        raise RuntimeError(f"IEEE-754 mismatch: got e0={got_e0} e1={got_e1}, expected e0={ref_e0} e1={ref_e1}")
    cyc, inst, steps = map(int, m_p.groups())
    print(f"NBODY {core}: PASS 0-ULP! cycles={cyc} inst={inst} IPC={inst/cyc:.3f} vfp_static_ops={vfp_ops} "
          f"e0={f_e0:.9f} (0x{got_e0}) e1={f_e1:.9f} (0x{got_e1}) fpscr=0x{fpscr}")


if __name__ == "__main__":
    main()
