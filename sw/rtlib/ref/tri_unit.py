"""Woop triangle test (future tri_unit)."""
import numpy as np
from .fp import f32, fma32, rcp32

EDGE_EPS = f32(2.0 ** -17)    # slightly widened edges: no cracks on shared edges


def woop_test(m, r):
    """m: (..., 3, 4) Woop rows. Returns t (inf on miss). Same operation order as tri_unit."""
    o, d = r['o'], r['d']
    def dot_o(row):
        return fma32(row[..., 0], o[0], fma32(row[..., 1], o[1], fma32(row[..., 2], o[2], row[..., 3])))
    def dot_d(row):
        return fma32(row[..., 0], d[0], fma32(row[..., 1], d[1], (row[..., 2].astype(np.float64) * d[2]).astype(np.float32)))
    Ou, Ov, Oz = dot_o(m[..., 0, :]), dot_o(m[..., 1, :]), dot_o(m[..., 2, :])
    Du, Dv, Dz = dot_d(m[..., 0, :]), dot_d(m[..., 1, :]), dot_d(m[..., 2, :])
    with np.errstate(divide='ignore', invalid='ignore', over='ignore'):
        t = (-Oz.astype(np.float64) * rcp32(Dz)).astype(np.float32)
        u = fma32(t, Du, Ou)
        v = fma32(t, Dv, Ov)
        uv = (u + v).astype(np.float32)
        hit = (Dz != 0) & (t > 0) & (u >= -EDGE_EPS) & (v >= -EDGE_EPS) & (uv <= 1 + EDGE_EPS) & np.isfinite(t)
    return np.where(hit, t, np.float32(np.inf)).astype(np.float32)
