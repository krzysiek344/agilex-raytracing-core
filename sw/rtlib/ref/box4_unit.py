"""Quantized BVH4 node test, 4 children at once (future box4_unit)."""
import numpy as np
from .fp import f32, fma32
from .. import format as fmt


def box4_test(nd, r, t_closest):
    """Returns list of (t_near, child_index) for hit children, sorted by t_near."""
    invd, ood, octn = r['invd'], r['ood'], r['oct']
    A = np.ldexp(invd, nd['e']).astype(np.float32)          # exponent add in hardware
    B = fma32(nd['p'], invd, ood)
    qn = np.where(octn, nd['qhi'], nd['qlo'])              # near plane per axis
    qf = np.where(octn, nd['qlo'], nd['qhi'])
    with np.errstate(invalid='ignore', over='ignore'):
        tn = fma32(qn.astype(np.float32), A, B)            # (4, 3)
        tf = fma32(qf.astype(np.float32), A, B)
    tmin = np.maximum(tn.max(1), f32(0))
    tmax = np.minimum(tf.min(1), f32(t_closest))
    out = []
    for c in range(4):
        if nd['type'][c] != fmt.T_EMPTY and tmin[c] <= tmax[c]:
            out.append((tmin[c], c))
    out.sort(key=lambda x: x[0])
    return out
