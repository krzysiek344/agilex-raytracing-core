"""Whole-image renders: golden brute force (float64) and the hardware model, plus comparison."""
import math
import numpy as np
from .raygen import camera, raygen, ray_prep
from .tri_unit import bw_test, woop_test, EDGE_EPS
from .trav import traverse
from .. import pack


def mt_hit_all(o, d, tris):
    """Moller-Trumbore in float64 against all triangles: (t, index) of the closest hit."""
    o, d = o.astype(np.float64), d.astype(np.float64)
    v0, e1, e2 = tris[:, 0].astype(np.float64), (tris[:, 1] - tris[:, 0]).astype(np.float64), (tris[:, 2] - tris[:, 0]).astype(np.float64)
    p = np.cross(d, e2)
    det = (e1 * p).sum(1)
    ok = np.abs(det) > 1e-18
    inv = np.where(ok, 1.0 / np.where(ok, det, 1), 0)
    s = o - v0
    u = (s * p).sum(1) * inv
    q = np.cross(s, e1)
    v = (d * q).sum(1) * inv
    t = (e2 * q).sum(1) * inv
    e = float(EDGE_EPS)
    hit = ok & (u >= -e) & (v >= -e) & (u + v <= 1 + e) & (t > 0)
    if not hit.any():
        return math.inf, -1
    t = np.where(hit, t, np.inf)
    i = int(t.argmin())
    return float(t[i]), i


SKY = np.array([0.15, 0.2, 0.3])


def shade(scene, tri, mat, d):
    """Simple preview colour: material colour times |cos| between normal and ray."""
    n = np.cross(tri[1] - tri[0], tri[2] - tri[0]).astype(np.float64)
    n /= np.linalg.norm(n) or 1
    dd = d.astype(np.float64) / np.linalg.norm(d)
    c = scene.mat_color[mat] * (0.2 + 0.8 * abs(float(n @ dd)))
    return np.clip(c + np.minimum(scene.mat_emission[mat], 1), 0, 1)


def render(scene, w, h, mode, mem=None, order=None):
    """mode: 'brute' (MT, float64), 'woop' / 'bw' (one test, all triangles), 'bvh' (memory images).
    Returns image (h, w, 3), id map and distance map (h, w) and stats."""
    cam = camera(scene, w, h)
    img = np.zeros((h, w, 3))
    ids = np.full((h, w), -1, int)
    ts_map = np.full((h, w), np.inf)
    stats = dict(nodes=0, tris=0, culled=0, max_stack=0)
    if mode == 'woop':
        woop_all = np.array([pack.woop_matrix(*t) for t in scene.tris], np.float32)
    elif mode == 'bw':
        bw_m, bw_k = (np.array(a) for a in zip(*(pack.bw_matrix(*t) for t in scene.tris)))
    for y in range(h):
        for x in range(w):
            o, d = raygen(cam, x, y)
            if mode == 'brute':
                t, i = mt_hit_all(o, d, scene.tris)
            else:
                r = ray_prep(o, d)
                if mode in ('woop', 'bw'):
                    ts = woop_test(woop_all, r) if mode == 'woop' else bw_test(bw_m, bw_k, r)
                    i = int(ts.argmin()) if np.isfinite(ts.min()) else -1
                    t = float(ts.min())
                else:
                    t, k = traverse(mem, r, stats=stats)
                    i = int(order[k]) if k >= 0 else -1
            ids[y, x] = i
            ts_map[y, x] = t
            img[y, x] = SKY if i < 0 else shade(scene, scene.tris[i], scene.tri_mat[i], d)
    stats['rays'] = w * h
    return img, ids, ts_map, stats


def write_ppm(path, img):
    g = (np.clip(img, 0, 1) ** (1 / 2.2) * 255 + 0.5).astype(np.uint8)
    with open(path, "wb") as fh:
        fh.write(f"P6 {img.shape[1]} {img.shape[0]} 255\n".encode())
        fh.write(g.tobytes())


def compare(ids_a, t_a, ids_b, t_b, rel=1e-3):
    """Pixels that hit different triangles, and those of them that are real errors
    (hit vs miss, or a different distance), not ties on a shared edge or corner."""
    diff = ids_a != ids_b
    hitmiss = (ids_a < 0) != (ids_b < 0)
    both = diff & ~hitmiss
    far = np.zeros_like(diff)
    far[both] = np.abs(t_a[both] - t_b[both]) > rel * np.maximum(t_a[both], t_b[both])
    return int(diff.sum()), int((diff & hitmiss).sum() + far.sum())
