"""BVH4 build: binned SAH binary tree, then collapsed to 4 children per node."""
import numpy as np

MAX_LEAF = 4
BINS = 16


class BNode:                      # binary build node
    def __init__(self, lo, hi, tris=None, kids=None):
        self.lo, self.hi = lo, hi
        self.tris = tris              # leaf: triangle indices
        self.kids = kids or []

    @property
    def leaf(self):
        return self.tris is not None


def _area(lo, hi):
    d = np.maximum(hi - lo, 0)
    return 2 * (d[0] * d[1] + d[1] * d[2] + d[2] * d[0])


def _build(idx, tlo, thi, cen):
    lo, hi = tlo[idx].min(0), thi[idx].max(0)
    if len(idx) <= MAX_LEAF:
        return BNode(lo, hi, tris=idx)
    clo, chi = cen[idx].min(0), cen[idx].max(0)
    best = None
    for ax in range(3):
        ext = chi[ax] - clo[ax]
        if ext <= 0:
            continue
        b = np.minimum(((cen[idx, ax] - clo[ax]) / ext * BINS).astype(int), BINS - 1)
        for s in range(1, BINS):
            l, r = idx[b < s], idx[b >= s]
            if len(l) == 0 or len(r) == 0:
                continue
            cost = (_area(tlo[l].min(0), thi[l].max(0)) * len(l) +
                    _area(tlo[r].min(0), thi[r].max(0)) * len(r))
            if best is None or cost < best[0]:
                best = (cost, l, r)
    if best is None:                                   # identical centroids: split in half
        h = len(idx) // 2
        l, r = idx[:h], idx[h:]
    else:
        l, r = best[1], best[2]
    return BNode(lo, hi, kids=[_build(l, tlo, thi, cen), _build(r, tlo, thi, cen)])


def build_binary(tris):
    tlo, thi = tris.min(1), tris.max(1)
    cen = (tlo + thi) * 0.5
    return _build(np.arange(len(tris)), tlo, thi, cen)


class Node4:
    def __init__(self, lo, hi, kind, ref):
        self.lo, self.hi = lo, hi     # (k, 3) child boxes
        self.kind = kind              # 'node' or 'leaf' per child
        self.ref = ref                # Node4 or array of triangle indices


def collapse(b):
    """Turn a binary node into a BVH4 node by pulling up the largest internal children."""
    if b.leaf:                                         # whole scene fits in one leaf
        kids = [b]
    else:
        kids = list(b.kids)
        while len(kids) < 4:
            inner = [k for k in kids if not k.leaf]
            if not inner:
                break
            big = max(inner, key=lambda k: _area(k.lo, k.hi))
            i = kids.index(big)
            kids[i:i + 1] = big.kids
    return Node4(
        lo=np.array([k.lo for k in kids], np.float32),
        hi=np.array([k.hi for k in kids], np.float32),
        kind=['leaf' if k.leaf else 'node' for k in kids],
        ref=[k.tris if k.leaf else collapse(k) for k in kids],
    )


def build_bvh4(tris):
    return collapse(build_binary(tris))
