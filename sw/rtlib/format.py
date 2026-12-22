"""Memory word formats: the single definition used by pack.py (writer) and ref/ (reader).

Node word, 400 bits (LSB first):
  [  0: 95]  p.x, p.y, p.z            FP32, node box corner
  [ 96:119]  e.x, e.y, e.z            int8, plane = p + q * 2^e
  [120:311]  child c, axis a: lo, hi  uint8, bit = 120 + 48c + 16a (+8 for hi)
  [312:343]  meta c0..c3              [7:6] type 0 empty / 1 node / 2 leaf, [2:0] triangle count
  [344:359]  node_base                inner children are stored at node_base, node_base+1, ...
  [360:375]  tri_base                 leaf triangles are stored from tri_base, child after child
Triangle word, 400 bits (Baldwin-Weber test, see pack.py):
  [  0: 95]  m0, m1, m2               FP32, row u
  [ 96:191]  m3, m4, m5               FP32, row v
  [192:287]  m6, m7, m8               FP32, row z
  [288:289]  k                        dominant axis of the normal, 0 x / 1 y / 2 z
  [290:399]  0                        unused
Attribute word, 40 bits: [7:0] material id, [23:8] normal oct u, [39:24] normal oct v (signed Q1.15).
"""
import numpy as np

WORD_BITS = 400
ATTR_BITS = 40
T_EMPTY, T_NODE, T_LEAF = 0, 1, 2

TRI_K_POS = 288
TRI_AXES = np.array([(0, 1, 2), (1, 2, 0), (2, 0, 1)])   # k -> axes (k, a, b)

P_POS, E_POS, Q_POS, META_POS, NODE_BASE_POS, TRI_BASE_POS = 0, 96, 120, 312, 344, 360


def bits(x):
    return int(np.float32(x).view(np.uint32))


def from_bits(b):
    return np.uint32(b).view(np.float32)


def q_pos(c, a, hi):
    return Q_POS + 48 * c + 16 * a + (8 if hi else 0)


def encode_node(p, e, qlo, qhi, types, counts, node_base, tri_base):
    w = 0
    for a in range(3):
        w |= bits(p[a]) << (P_POS + 32 * a)
        w |= (int(e[a]) & 0xFF) << (E_POS + 8 * a)
    for c in range(len(types)):
        for a in range(3):
            w |= int(qlo[c][a]) << q_pos(c, a, False)
            w |= int(qhi[c][a]) << q_pos(c, a, True)
        w |= ((types[c] << 6) | counts[c]) << (META_POS + 8 * c)
    return w | (node_base << NODE_BASE_POS) | (tri_base << TRI_BASE_POS)


def decode_node(w):
    f = lambda pos, n: (w >> pos) & ((1 << n) - 1)
    s8 = lambda x: x - 256 if x >= 128 else x
    meta = [f(META_POS + 8 * c, 8) for c in range(4)]
    return dict(
        p=np.array([from_bits(f(P_POS + 32 * a, 32)) for a in range(3)], np.float32),
        e=np.array([s8(f(E_POS + 8 * a, 8)) for a in range(3)], int),
        qlo=np.array([[f(q_pos(c, a, False), 8) for a in range(3)] for c in range(4)], int),
        qhi=np.array([[f(q_pos(c, a, True), 8) for a in range(3)] for c in range(4)], int),
        type=[m >> 6 for m in meta], count=[m & 7 for m in meta],
        node_base=f(NODE_BASE_POS, 16), tri_base=f(TRI_BASE_POS, 16))


def child_refs(d):
    """Address of every child: node index, (first triangle, count), or None."""
    refs, ni, ti = [], d['node_base'], d['tri_base']
    for t, cnt in zip(d['type'], d['count']):
        if t == T_NODE:
            refs.append(ni)
            ni += 1
        elif t == T_LEAF:
            refs.append((ti, cnt))
            ti += cnt
        else:
            refs.append(None)
    return refs


def encode_tri(m, k):
    w = int(k) << TRI_K_POS
    for i, x in enumerate(np.asarray(m, np.float32).reshape(-1)):
        w |= bits(x) << (32 * i)
    return w


def decode_tri(w):
    m = np.array([from_bits((w >> (32 * i)) & 0xFFFFFFFF) for i in range(9)], np.float32).reshape(3, 3)
    return m, (w >> TRI_K_POS) & 3


def encode_attr(mat, oct_u, oct_v):
    return (int(mat) & 0xFF) | (oct_u << 8) | (oct_v << 24)
