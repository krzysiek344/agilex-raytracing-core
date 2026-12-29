#!/usr/bin/env python3

import argparse
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import numpy as np
from rtlib.bvh import build_bvh4
from rtlib import pack, format as fmt
from rtlib.format import T_EMPTY, T_LEAF, T_NODE, bits, child_refs, decode_node, encode_node
from rtlib.ref.fp import fma32, rcp32, rsqrt32
from rtlib.pack import bw_matrix, pack_scene, quantize
from rtlib.ref.box4_unit import box4_test
from rtlib.ref.raygen import camera, raygen, ray_prep
from rtlib.ref.shade import SKY_COLOR, material_table, rgb565, shade_hit
from rtlib.ref.trav import Mem, traverse
from rtlib.ref.tri_unit import bw_test
from rtlib.scene import cornell

N_RANDOM = 256

# must match tb_ray_gen.sv and rt_pkg.sv (CAM_DEFAULT is the 800x600 Cornell camera)
RAYGEN_W, RAYGEN_H = 16, 8
RAY_PREP_N = 64     # must match tb_ray_prep.sv, more than FIFO_DEPTH
TRI_N = 4096        # must match tb_tri_intersect.sv
N_WALL_TRIS = 10    # cornell() starts with 5 walls, 2 triangles each
BOX4_N = 4096       # must match tb_box4_intersect.sv
CAM_W, CAM_H = 800, 600
IMG_W, IMG_H = 80, 60   # must match tb_trav_fsm.sv and tb_rt_core.sv
TRAV_RANDOM = 1000  # rays from random points in the box, must match tb_trav_fsm.sv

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


def tri_vectors(out, rng):
    """Rays aimed at Cornell triangles: inside, near the edges, exactly at vertices, parallel, behind."""
    tris = cornell().tris
    words, hits = [], 0
    for i in range(TRI_N):
        # vertex rays only on the walls: on tiny triangles 1 ulp of fp_rcp can move u, v by more than EDGE_EPS
        tri = tris[rng.integers(N_WALL_TRIS if i % 8 == 2 else len(tris))]
        m, k = bw_matrix(*tri)
        o = rng.uniform(-3, 3, 3).astype(np.float32)
        u, v = rng.uniform(-0.2, 1.2, 2)                   # around the triangle, about 1/3 inside
        if i % 8 == 1:
            u = rng.choice([-1e-3, 1e-3])                  # just outside / inside an edge
        if i % 8 == 2:
            u, v = [(0, 0), (1, 0), (0, 1)][i // 8 % 3]    # vertex
        d = tri[0] + u * (tri[1] - tri[0]) + v * (tri[2] - tri[0]) - o
        if i % 8 == 3:
            d = -d                                         # triangle behind the ray
        if i % 8 == 4:
            d = tri[1] - tri[0]                            # parallel to the triangle
        r = ray_prep(o, d.astype(np.float32))
        t = bw_test(m, k, r)
        hit = bool(np.isfinite(t))
        hits += hit
        words += [bits(x) for x in r["o"]] + [bits(x) for x in r["d"]]
        words += [bits(x) for x in m.reshape(-1)] + [k, int(hit), bits(t)]
    write_hex(os.path.join(out, "tri_intersect.hex"), words)
    return hits


def random_node(rng):
    """Node with random child boxes, child types (also empty) and addresses."""
    lo = rng.uniform(-3, 2, (4, 3))
    hi = lo + rng.uniform(0, 3, (4, 3))
    types = [int(t) for t in rng.choice([T_EMPTY, T_NODE, T_LEAF], 4, p=[0.2, 0.4, 0.4])]
    counts = [int(rng.integers(1, 5)) if t == T_LEAF else 0 for t in types]
    node_base, tri_base = (int(b) for b in rng.integers(0, 65000, 2))
    return encode_node(*quantize(lo, hi), types, counts, node_base, tri_base)


def box4_vectors(out, rng):
    """Cornell and random nodes. Rays: at a child box, behind, from inside, along an axis, limited by t_closest."""
    scene = cornell()
    cornell_nodes = pack_scene(scene, build_bvh4(scene.tris))[0]
    words, hits = [], 0
    for i in range(BOX4_N):
        word = cornell_nodes[rng.integers(len(cornell_nodes))] if i % 2 == 0 else random_node(rng)
        nd = decode_node(word)
        refs = child_refs(nd)

        c = rng.integers(4)
        q = nd["qlo"][c] + rng.uniform(0, 1, 3) * (nd["qhi"][c] - nd["qlo"][c])
        target = nd["p"] + q * 2.0 ** nd["e"]              # random point in child box c
        o = rng.uniform(-3, 3, 3)
        d = target - o                                     # target is at t = 1
        t_closest = np.inf
        case = i // 2 % 8
        if case == 1:
            d = -d                                         # box behind the ray
        if case == 2:
            o, d = target, rng.uniform(-1, 1, 3)           # origin inside the box, t_near = 0
        if case == 3:
            a = rng.integers(3)                            # along an axis, 2 components clamped to D_EPS
            d = np.zeros(3)
            d[a] = rng.choice([-1.0, 1.0])
            o = target - 4 * d
        if case >= 6:
            t_closest = rng.uniform(0, 1.5)
        r = ray_prep(o.astype(np.float32), d.astype(np.float32))
        found = box4_test(nd, r, t_closest)
        hits += len(found)

        words += [bits(x) for x in r["invd"]] + [bits(x) for x in r["ood"]]
        words += [int(r["oct"][0]) | int(r["oct"][1]) << 1 | int(r["oct"][2]) << 2, bits(t_closest)]
        words += [word >> (32 * k) for k in range(13)]
        for t_near, c in found:                            # nearest first: {hit, leaf, tri_count, addr}, t_near
            leaf = nd["type"][c] == T_LEAF
            addr = refs[c][0] if leaf else refs[c]
            words += [1 << 20 | int(leaf) << 19 | nd["count"][c] << 16 | addr, bits(t_near)]
        words += [0, 0] * (4 - len(found))
    write_hex(os.path.join(out, "box4_intersect.hex"), words)
    return hits


def scene_mem_vectors(out):
    """Cornell memory images, the same files as from build_scene.py."""
    scene = cornell()
    nodes, tris, attrs, _ = pack_scene(scene, build_bvh4(scene.tris))
    pack.write_hex(os.path.join(out, "nodes.hex"), nodes, fmt.NODE_BITS)
    pack.write_hex(os.path.join(out, "tris.hex"), tris, fmt.TRI_BITS)
    pack.write_hex(os.path.join(out, "attrs.hex"), attrs, fmt.ATTR_BITS)
    write_hex(os.path.join(out, "scene_mem_count.hex"), [len(nodes), len(tris)])
    return len(nodes), len(tris)


def image_vectors(out, rng):
    """trav_fsm: camera rays of a small Cornell image, then random rays from inside the box.
    rt_core: RGB565 of every pixel of the same image, and its camera."""
    scene = cornell()
    nodes, tris, attrs, _ = pack_scene(scene, build_bvh4(scene.tris))
    mem = Mem(nodes, tris)
    cam = camera(scene, IMG_W, IMG_H)
    write_hex(os.path.join(out, "rt_core_cam.hex"), [bits(v) for vec in cam for v in vec])

    rays = [raygen(cam, x, y) for y in range(IMG_H) for x in range(IMG_W)]
    rays += [(rng.uniform([-0.9, 0.1, -0.9], [0.9, 1.9, 0.9]).astype(np.float32),
              rng.uniform(-1, 1, 3).astype(np.float32)) for _ in range(TRAV_RANDOM)]

    materials = material_table(scene)
    words, colors = [], []
    stats = dict(nodes=0, tris=0, culled=0, max_stack=0)
    for i, (o, d) in enumerate(rays):
        r = ray_prep(o, d)
        t, tri = traverse(mem, r, stats=stats)
        hit = tri >= 0
        words += [bits(v) for key in ("o", "d", "invd", "ood") for v in r[key]]
        words += [int(r["oct"][0]) | int(r["oct"][1]) << 1 | int(r["oct"][2]) << 2]
        words += [int(hit), bits(t), tri if hit else 0]
        if i < IMG_W * IMG_H:
            colors.append(rgb565(shade_hit(attrs[tri], materials) if hit else SKY_COLOR))
    write_hex(os.path.join(out, "trav_fsm.hex"), words)
    write_hex(os.path.join(out, "rt_core_px.hex"), colors)
    return len(rays), stats


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, help="output folder")
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)

    n = fp_vectors(a.out, np.random.default_rng(1))
    raygen_vectors(a.out)
    ray_prep_vectors(a.out, np.random.default_rng(2))
    hits = tri_vectors(a.out, np.random.default_rng(3))
    print(f"triangle tests: {TRI_N}, hits {hits}")
    hits = box4_vectors(a.out, np.random.default_rng(4))
    print(f"box4 tests: {BOX4_N}, children hit {hits}")
    n_nodes, n_tris = scene_mem_vectors(a.out)
    print(f"scene_mem: {n_nodes} nodes, {n_tris} triangles")
    n_rays, stats = image_vectors(a.out, np.random.default_rng(5))
    print(f"trav_fsm: {n_rays} rays, {stats['nodes']} node tests, {stats['tris']} triangle tests, "
          f"max stack {stats['max_stack']}")
    print(f"vectors: {n} per FP unit, raygen {RAYGEN_W}x{RAYGEN_H} -> {a.out}")


if __name__ == "__main__":
    main()
