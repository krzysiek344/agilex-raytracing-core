#!/usr/bin/env python3
"""Render a built scene with the reference model and compare the methods.

  python3 sw/tools/render.py scenes/cornell --mode all --w 160 --h 120
Modes: brute (Moller-Trumbore, float64), bw (hardware triangle test on all triangles),
woop (Woop test on all triangles, for comparison), bvh (hardware traversal reading nodes.hex / tris.hex),
all (all of them + comparison).
"""
import argparse
import os
import sys
import time

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import numpy as np
from rtlib import pack
from rtlib.ref import render as rr
from rtlib.ref.trav import Mem, STACK_DEPTH
from rtlib.scene import Scene


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("dir", help="output folder of build_scene.py")
    ap.add_argument("--mode", default="bvh", choices=["brute", "woop", "bw", "bvh", "all"])
    ap.add_argument("--w", type=int, default=160)
    ap.add_argument("--h", type=int, default=120)
    a = ap.parse_args()

    sc = Scene.load(os.path.join(a.dir, "scene.npz"))
    order = np.load(os.path.join(a.dir, "order.npy"))
    mem = Mem(pack.read_hex(os.path.join(a.dir, "nodes.hex")),
                  pack.read_hex(os.path.join(a.dir, "tris.hex")))
    modes = ["brute", "woop", "bw", "bvh"] if a.mode == "all" else [a.mode]
    ids, ts = {}, {}
    for m in modes:
        t0 = time.time()
        img, ids[m], ts[m], st = rr.render(sc, a.w, a.h, m, mem, order)
        path = os.path.join(a.dir, f"render_{m}.ppm")
        rr.write_ppm(path, img)
        print(f"{m:5s}: {path}  ({time.time() - t0:.1f} s)")
        if m == "bvh":
            n = st["rays"]
            passes = (st["nodes"] + st["tris"] + st["culled"]) / n
            print(f"       per ray: {st['nodes'] / n:.1f} nodes, {st['tris'] / n:.1f} triangles, "
                  f"{st['culled'] / n:.2f} culled pops -> {passes:.1f} passes")
            print(f"       max stack: {st['max_stack']} entries (hardware: {STACK_DEPTH})")
            # Primary rays only; shadows/reflections roughly x2 (see the plan).
            fps = 3 * 200e6 * 0.8 / (800 * 600 * passes * 2.2)
            print(f"       ~{fps:.0f} fps estimate (3 cores, 200 MHz, 2 lights, 800x600)")
    if len(modes) > 1:
        for m in modes[1:]:
            diff, real = rr.compare(ids["brute"], ts["brute"], ids[m], ts[m])
            print(f"{m} vs brute: {diff} pixels hit another triangle, {real} of them a different "
                  f"surface (0 = OK, the rest are ties on shared edges)")


if __name__ == "__main__":
    main()
