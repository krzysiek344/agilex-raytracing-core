#!/usr/bin/env python3

import argparse
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import numpy as np
from rtlib.format import bits
from rtlib.ref.fp import fma32, rcp32, rsqrt32
from rtlib.ref.raygen import camera, raygen, ray_prep
from rtlib.scene import cornell

N_RANDOM = 256

# must match tb_ray_gen.sv and rt_pkg.sv (CAM_DEFAULT is the 800x600 Cornell camera)
RAYGEN_W, RAYGEN_H = 16, 8
RAY_PREP_N = 64     # must match tb_ray_prep.sv, more than FIFO_DEPTH
CAM_W, CAM_H = 800, 600

# special values: zeros, ones, powers of two, tiny and huge normals
EDGE = np.array([0.0, -0.0, 1.0, -1.0, 2.0, 0.5, 3.0, 1e-30, -1e-30, 1e30, -1e30,
                 2.0 ** -126, 1.0 + 2.0 ** -23, 0.1, -7.25], np.float32)


def write_hex(path, words):
    with open(path, "w") as f:
        for w in words:
            f.write(f"{int(w) & 0xFFFFFFFF:08x}\n")


def random_floats(rng, n):
    """Random normal floats, sign and exponent spread over [2^-20, 2^20]."""
    mant = rng.uniform(1.0, 2.0, n)
    exp = rng.integers(-20, 21, n)
    sign = rng.choice([-1.0, 1.0], n)
    return (sign * mant * 2.0 ** exp).astype(np.float32)


def fp_vectors(out, rng):
    a = np.concatenate([EDGE, random_floats(rng, N_RANDOM)])
    b = np.concatenate([EDGE[::-1], random_floats(rng, N_RANDOM)])
    c = np.concatenate([np.roll(EDGE, 3), random_floats(rng, N_RANDOM)])
    words = []
    for x, y, z in zip(a, b, c):
        words += [bits(x), bits(y), bits(z), bits(fma32(x, y, z))]
    write_hex(os.path.join(out, "fp_fma.hex"), words)

    words = []
    for x in a:
        words += [bits(x), bits(rcp32(x))]
    write_hex(os.path.join(out, "fp_rcp.hex"), words)

    words = []
    for x in np.abs(a):                                  # rsqrt only for x >= 0
        words += [bits(x), bits(rsqrt32(x))]
    write_hex(os.path.join(out, "fp_rsqrt.hex"), words)
    write_hex(os.path.join(out, "fp_count.hex"), [len(a)])
    return len(a)


def raygen_vectors(out):
    cam = camera(cornell(), CAM_W, CAM_H)
    o, dir0, dx, dy = cam
    write_hex(os.path.join(out, "raygen_cam.hex"), [bits(v) for vec in (o, dir0, dx, dy) for v in vec])

    words = []
    for y in range(RAYGEN_H):
        for x in range(RAYGEN_W):
            _, d = raygen(cam, x, y)
            words += [bits(v) for v in d]
    write_hex(os.path.join(out, "raygen_dir.hex"), words)


def ray_prep_vectors(out, rng):
    # direction components that hit the clamp: zeros, tiny, denormal
    special = np.array([0.0, -0.0, 1e-20, -1e-20, 2.0 ** -140, -(2.0 ** -140), 1.0, -1.0], np.float32)
    words = []
    for i in range(RAY_PREP_N):
        o = rng.uniform(-5, 5, 3).astype(np.float32)
        d = rng.uniform(-1, 1, 3).astype(np.float32)
        if i < len(special):
            d[i % 3] = special[i]
        r = ray_prep(o, d)
        words += [bits(v) for v in o] + [bits(v) for v in d]
        words += [bits(v) for v in r["d"]] + [bits(v) for v in r["invd"]] + [bits(v) for v in r["ood"]]
        words += [int(r["oct"][0]) | int(r["oct"][1]) << 1 | int(r["oct"][2]) << 2]
    write_hex(os.path.join(out, "ray_prep.hex"), words)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, help="output folder")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)

    n = fp_vectors(a.out, np.random.default_rng(1))
    raygen_vectors(a.out)
    ray_prep_vectors(a.out, np.random.default_rng(2))
    print(f"vectors: {n} per FP unit, raygen {RAYGEN_W}x{RAYGEN_H} -> {a.out}")


if __name__ == "__main__":
    main()
