"""Traversal loop with stack, closest-hit and any-hit (future trav_core)."""
import math
import numpy as np
from .fp import f32, trunc20
from .box4_unit import box4_test
from .tri_unit import woop_test
from .. import format as fmt

STACK_DEPTH = 16


class Mem:
    """Scene memories as the hardware sees them (decoded once for speed)."""
    def __init__(self, node_words, tri_words):
        self.nodes = [fmt.decode_node(w) for w in node_words]
        for nd in self.nodes:
            nd['refs'] = fmt.child_refs(nd)
        self.tris = np.array([fmt.decode_tri(w) for w in tri_words], np.float32)


def traverse(mem, r, any_hit=False, t_max=np.inf, stats=None):
    """Closest (or any) hit. Returns (t, triangle index in memory order) or (inf, -1)."""
    t_best, i_best = f32(t_max), -1
    stack = []
    job = ('node', 0)
    while True:
        if job[0] == 'node':
            nd = mem.nodes[job[1]]
            if stats is not None:
                stats['nodes'] += 1
            hits = box4_test(nd, r, t_best)
            if hits:
                for tn, c in reversed(hits[1:]):            # farthest first, nearest on top
                    ref = nd['refs'][c]
                    stack.append((trunc20(tn), ('node', ref) if isinstance(ref, int) else ('leaf', ref)))
                ref = nd['refs'][hits[0][1]]
                job = ('node', ref) if isinstance(ref, int) else ('leaf', ref)
                if stats is not None:
                    stats['max_stack'] = max(stats['max_stack'], len(stack))
                continue
        else:
            first, cnt = job[1]
            for i in range(first, first + cnt):
                if stats is not None:
                    stats['tris'] += 1
                t = woop_test(mem.tris[i], r)
                if t < t_best:
                    t_best, i_best = t, i
                    if any_hit:
                        return t_best, i_best
        # pop
        job = None
        while stack:
            tn, j = stack.pop()
            if tn <= t_best:
                job = j
                break
            if stats is not None:
                stats['culled'] += 1
        if job is None:
            return (t_best, i_best) if i_best >= 0 else (math.inf, -1)
