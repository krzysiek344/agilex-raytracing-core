"""Scene -> memory images (formats are defined in format.py)."""
from collections import deque
import numpy as np
from . import format as fmt

E_MIN = -100


def woop_matrix(v0, v1, v2):
    v0, v1, v2 = (np.asarray(v, np.float64) for v in (v0, v1, v2))
    e1, e2 = v1 - v0, v2 - v0
    n = np.cross(e1, e2)
    m = np.linalg.inv(np.column_stack([e1, e2, n]))      # world -> (u, v, z)
    t = -m @ v0
    return np.hstack([m, t[:, None]]).astype(np.float32)  # rows: u, v, z


def bw_matrix(v0, v1, v2):
    """Baldwin-Weber: like woop_matrix, but the third edge is the world axis k instead of the normal.
    Column k of the matrix is then always (0, 0, 1) and is not stored.
    Returns m (3, 3), rows u, v, z, columns (axis a, axis b, constant), and k."""
    v0, v1, v2 = (np.asarray(v, np.float64) for v in (v0, v1, v2))
    e1, e2 = v1 - v0, v2 - v0
    k = int(np.abs(np.cross(e1, e2)).argmax())           # dominant axis of the normal
    m = np.linalg.inv(np.column_stack([e1, e2, np.eye(3)[k]]))
    t = -m @ v0
    _, a, b = fmt.TRI_AXES[k]
    return np.column_stack([m[:, a], m[:, b], t]).astype(np.float32), k


def oct_encode(n):
    n = np.asarray(n, np.float64)
    s = np.abs(n).sum()
    n = n / s if s > 0 else np.array([0.0, 0.0, 1.0])
    u, v = n[0], n[1]
    if n[2] < 0:
        u, v = (1 - abs(n[1])) * np.sign(n[0] or 1), (1 - abs(n[0])) * np.sign(n[1] or 1)
    q = lambda x: int(np.clip(round(x * 32767), -32767, 32767)) & 0xFFFF
    return q(u), q(v)


def quantize(lo, hi):
    """Conservative 8-bit child boxes relative to the node box. Returns p, e, qlo, qhi."""
    p = lo.min(0).astype(np.float32)
    ext = hi.max(0).astype(np.float64) - p
    e = np.empty(3, int)
    for a in range(3):
        e[a] = E_MIN if ext[a] <= 0 else max(E_MIN, int(np.ceil(np.log2(ext[a] / 255.0))))
        while ext[a] > 255.0 * 2.0 ** e[a]:
            e[a] += 1
    s = 2.0 ** e
    qlo = np.clip(np.floor((lo - p) / s), 0, 255).astype(int)
    qhi = np.clip(np.ceil((hi - p) / s), 0, 255).astype(int)
    return p, e, qlo, qhi


def layout(root):
    """BFS order: node index, and for every node its node_base and tri_base."""
    nodes, tri_order = [], []
    q = deque([root])
    next_node = 1
    while q:
        n = q.popleft()
        node_base = next_node
        tri_base = len(tri_order)
        for kind, ref in zip(n.kind, n.ref):
            if kind == 'node':
                q.append(ref)
                next_node += 1
            else:
                tri_order += list(ref)
        nodes.append((n, node_base, tri_base))
    return nodes, np.array(tri_order, int)


def encode_node(n, node_base, tri_base):
    p, e, qlo, qhi = quantize(n.lo, n.hi)
    types = [fmt.T_NODE if k == 'node' else fmt.T_LEAF for k in n.kind]
    counts = [0 if k == 'node' else len(r) for k, r in zip(n.kind, n.ref)]
    return fmt.encode_node(p, e, qlo, qhi, types, counts, node_base, tri_base)


def pack_scene(scene, root):
    nodes, order = layout(root)
    if len(nodes) >= 1 << 16 or len(order) >= 1 << 16:
        raise ValueError("scene too large for 16-bit pointers")
    tris = scene.tris[order]
    node_words = [encode_node(n, nb, tb) for n, nb, tb in nodes]
    tri_words = [fmt.encode_tri(*bw_matrix(*t)) for t in tris]
    attr_words = [fmt.encode_attr(scene.tri_mat[i], *oct_encode(np.cross(t[1] - t[0], t[2] - t[0])))
                  for i, t in zip(order, tris)]
    return node_words, tri_words, attr_words, order


def write_hex(path, words, width):
    nd = (width + 3) // 4
    with open(path, "w") as fh:
        for w in words:
            fh.write(f"{w:0{nd}X}\n")


def write_mif(path, words, width):
    nd = (width + 3) // 4
    with open(path, "w") as fh:
        fh.write(f"DEPTH = {len(words)};\nWIDTH = {width};\nADDRESS_RADIX = HEX;\nDATA_RADIX = HEX;\nCONTENT BEGIN\n")
        for i, w in enumerate(words):
            fh.write(f"  {i:X} : {w:0{nd}X};\n")
        fh.write("END;\n")


def read_hex(path):
    with open(path) as fh:
        return [int(l, 16) for l in fh if l.strip()]


def m20k_blocks(depth, width):
    return -(-depth // 512) * -(-width // 40)
