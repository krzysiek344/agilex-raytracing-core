import numpy as np
import pytest
from rtlib import bvh, pack, format as fmt
from rtlib.ref import render as rr
from rtlib.ref.raygen import ray_prep
from rtlib.ref.tri_unit import woop_test
from rtlib.ref.trav import Mem, STACK_DEPTH
from rtlib.scene import Scene, cornell


@pytest.fixture(scope="module")
def built():
    sc = cornell()
    root = bvh.build_bvh4(sc.tris)
    nodes, tris, attrs, order = pack.pack_scene(sc, root)
    return sc, root, nodes, tris, order


def test_scene_roundtrip(tmpdir):
    sc = cornell()
    path = str(tmpdir.join("s.npz"))
    sc.save(path)
    sc2 = Scene.load(path)
    assert np.array_equal(sc.tris, sc2.tris) and sc.cam_fov_y == sc2.cam_fov_y


def test_woop_matches_mt():
    rng = np.random.RandomState(1)
    tris = rng.uniform(-1, 1, (200, 3, 3)).astype(np.float32)
    woop = np.array([pack.woop_matrix(*t) for t in tris], np.float32)
    bad = 0
    for _ in range(300):
        o = rng.uniform(-3, 3, 3).astype(np.float32)
        d = (rng.uniform(-1, 1, 3) - o * 0.3).astype(np.float32)
        t_mt, i_mt = rr.mt_hit_all(o, d, tris)
        ts = woop_test(woop, ray_prep(o, d))
        i_w = int(ts.argmin()) if np.isfinite(ts.min()) else -1
        if i_w != i_mt:
            bad += 1
        elif i_w >= 0:
            assert abs(ts[i_w] - t_mt) <= 1e-4 * max(1, t_mt)
    assert bad <= 5            # only rays grazing an edge may differ


def test_bvh_contains_every_triangle_once(built):
    sc, _, _, _, order = built
    assert sorted(order.tolist()) == list(range(len(sc.tris)))


def test_quantized_boxes_are_conservative(built):
    sc, root, nodes, _, order = built
    layout, _ = pack.layout(root)
    for (n, _, _), w in zip(layout, nodes):
        d = fmt.decode_node(w)
        s = 2.0 ** d['e']
        for c in range(len(n.kind)):
            assert np.all(d['p'] + d['qlo'][c] * s <= n.lo[c])
            assert np.all(d['p'] + d['qhi'][c] * s >= n.hi[c])


def test_leaf_triangles_inside_child_box(built):
    sc, root, nodes, _, order = built
    mem_tris = sc.tris[order]
    for w in nodes:
        d = fmt.decode_node(w)
        s = 2.0 ** d['e']
        for c, r in enumerate(fmt.child_refs(d)):
            if isinstance(r, tuple):
                t = mem_tris[r[0]:r[0] + r[1]].reshape(-1, 3)
                assert np.all(t >= d['p'] + d['qlo'][c] * s - 1e-6)
                assert np.all(t <= d['p'] + d['qhi'][c] * s + 1e-6)


def test_bvh_traversal_matches_brute_force(built):
    sc, _, nodes, tris, order = built
    mem = Mem(nodes, tris)
    _, ids_b, t_b, _ = rr.render(sc, 40, 30, 'brute')
    _, ids_v, t_v, st = rr.render(sc, 40, 30, 'bvh', mem, order)
    diff, real = rr.compare(ids_b, t_b, ids_v, t_v)
    assert real == 0, f"{real} pixels hit a different surface"
    assert st['max_stack'] <= STACK_DEPTH
