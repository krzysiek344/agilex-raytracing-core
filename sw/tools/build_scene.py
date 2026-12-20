#!/usr/bin/env python3
"""Scene (.npz from Blender, or the built-in Cornell box) -> BVH4 -> memory images.

  python3 sw/tools/build_scene.py --builtin cornell --out scenes/cornell
  python3 sw/tools/build_scene.py scenes/my.npz --out scenes/my
"""
import argparse
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
import numpy as np
from rtlib import bvh, pack, format as fmt
from rtlib.scene import Scene, cornell


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("scene", nargs="?", help="scene .npz")
    ap.add_argument("--builtin", choices=["cornell"])
    ap.add_argument("--out", required=True)
    a = ap.parse_args()

    sc = cornell() if a.builtin else Scene.load(a.scene)
    area = np.linalg.norm(np.cross(sc.tris[:, 1] - sc.tris[:, 0], sc.tris[:, 2] - sc.tris[:, 0]), axis=1)
    keep = area > 1e-12
    if not keep.all():
        print(f"dropped {int((~keep).sum())} degenerate triangles")
        sc.tris, sc.tri_mat = sc.tris[keep], sc.tri_mat[keep]

    root = bvh.build_bvh4(sc.tris)
    nodes, tris, attrs, order = pack.pack_scene(sc, root)

    os.makedirs(a.out, exist_ok=True)
    sc.save(os.path.join(a.out, "scene.npz"))
    np.save(os.path.join(a.out, "order.npy"), order)
    for name, words, width in (("nodes", nodes, fmt.WORD_BITS), ("tris", tris, fmt.WORD_BITS),
                               ("attrs", attrs, fmt.ATTR_BITS)):
        pack.write_hex(os.path.join(a.out, f"{name}.hex"), words, width)
        pack.write_mif(os.path.join(a.out, f"{name}.mif"), words, width)

    m_nodes = pack.m20k_blocks(len(nodes), fmt.WORD_BITS)
    m_tris = pack.m20k_blocks(len(tris), fmt.WORD_BITS)
    m_attr = pack.m20k_blocks(len(attrs), fmt.ATTR_BITS)
    report = (f"triangles : {len(tris)}\n"
              f"nodes     : {len(nodes)}\n"
              f"M20K      : nodes {m_nodes} + tris {m_tris} per copy, attrs {m_attr}\n")
    open(os.path.join(a.out, "report.txt"), "w").write(report)
    print(report, end="")


if __name__ == "__main__":
    main()
