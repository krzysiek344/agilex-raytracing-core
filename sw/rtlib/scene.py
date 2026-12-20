"""Scene format shared by the Blender exporter, the BVH builder and the model."""
import numpy as np

LIGHT_POINT = 0
LIGHT_SUN = 1


class Scene:
    FIELDS = ("tris", "tri_mat", "mat_color", "mat_metallic", "mat_roughness", "mat_emission",
              "light_type", "light_pos", "light_color", "light_power",
              "cam_origin", "cam_forward", "cam_up", "cam_fov_y")

    def __init__(self, tris, tri_mat, mat_color, mat_metallic, mat_roughness, mat_emission,
                 light_type=None, light_pos=None, light_color=None, light_power=None,
                 cam_origin=(0, 1, 3), cam_forward=(0, 0, -1), cam_up=(0, 1, 0), cam_fov_y=50.0):
        self.tris = tris                  # (N, 3, 3) float32, Y up
        self.tri_mat = tri_mat            # (N,) uint8
        self.mat_color = mat_color        # (M, 3) float32, linear 0..1
        self.mat_metallic = mat_metallic  # (M,)
        self.mat_roughness = mat_roughness
        self.mat_emission = mat_emission  # (M, 3)
        self.light_type = np.zeros(0, np.uint8) if light_type is None else light_type
        self.light_pos = np.zeros((0, 3), np.float32) if light_pos is None else light_pos   # sun: direction
        self.light_color = np.zeros((0, 3), np.float32) if light_color is None else light_color
        self.light_power = np.zeros(0, np.float32) if light_power is None else light_power
        self.cam_origin = np.asarray(cam_origin, np.float32)
        self.cam_forward = np.asarray(cam_forward, np.float32)
        self.cam_up = np.asarray(cam_up, np.float32)
        self.cam_fov_y = float(cam_fov_y)  # degrees

    def save(self, path):
        np.savez(path, **{k: np.asarray(getattr(self, k)) for k in self.FIELDS})

    @staticmethod
    def load(path):
        d = np.load(path)
        kw = {k: d[k] for k in Scene.FIELDS if k in d.files}
        return Scene(**kw)


def _quad(a, b, c, d):
    return [[a, b, c], [a, c, d]]


def _box(lo, hi):
    x0, y0, z0 = lo
    x1, y1, z1 = hi
    p = [(x0, y0, z0), (x1, y0, z0), (x1, y1, z0), (x0, y1, z0),
         (x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)]
    f = [(0, 3, 2, 1), (4, 5, 6, 7), (0, 1, 5, 4), (2, 3, 7, 6), (1, 2, 6, 5), (0, 4, 7, 3)]
    out = []
    for a, b, c, d in f:
        out += _quad(p[a], p[b], p[c], p[d])
    return out


def _icosphere(center, r, subdiv):
    t = (1 + 5 ** 0.5) / 2
    v = [(-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0), (0, -1, t), (0, 1, t),
         (0, -1, -t), (0, 1, -t), (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1)]
    v = [np.array(p, float) / np.linalg.norm(p) for p in v]
    f = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11), (1, 5, 9), (5, 11, 4),
         (11, 10, 2), (10, 7, 6), (7, 1, 8), (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8),
         (3, 8, 9), (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
    tris = [(v[a], v[b], v[c]) for a, b, c in f]
    for _ in range(subdiv):
        nt = []
        for a, b, c in tris:
            ab, bc, ca = [(p + q) / np.linalg.norm(p + q) for p, q in ((a, b), (b, c), (c, a))]
            nt += [(a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)]
        tris = nt
    c = np.array(center, float)
    return [[c + r * p for p in t] for t in tris]


def cornell():
    """Built-in test scene: Cornell box, two blocks and an icosphere (~360 triangles)."""
    groups = []  # (triangles, material)
    groups.append((_quad((-1, 0, -1), (1, 0, -1), (1, 0, 1), (-1, 0, 1))[::-1], 0))   # floor
    groups.append((_quad((-1, 2, -1), (-1, 2, 1), (1, 2, 1), (1, 2, -1))[::-1], 0))   # ceiling
    groups.append((_quad((-1, 0, -1), (-1, 2, -1), (1, 2, -1), (1, 0, -1))[::-1], 0))  # back
    groups.append((_quad((-1, 0, -1), (-1, 0, 1), (-1, 2, 1), (-1, 2, -1))[::-1], 1))  # left red
    groups.append((_quad((1, 0, -1), (1, 2, -1), (1, 2, 1), (1, 0, 1))[::-1], 2))      # right green
    groups.append((_quad((-0.3, 1.99, -0.3), (0.3, 1.99, -0.3), (0.3, 1.99, 0.3), (-0.3, 1.99, 0.3)), 3))
    groups.append((_box((-0.65, 0, -0.6), (-0.05, 1.2, 0.0)), 0))
    groups.append((_box((0.15, 0, 0.1), (0.7, 0.5, 0.65)), 0))
    groups.append((_icosphere((0.42, 0.85, 0.38), 0.33, 2), 4))
    tris, mats = [], []
    for t, m in groups:
        tris += t
        mats += [m] * len(t)
    return Scene(
        tris=np.array(tris, np.float32),
        tri_mat=np.array(mats, np.uint8),
        mat_color=np.array([[.73, .73, .73], [.65, .05, .05], [.12, .45, .15], [1, 1, 1], [.9, .9, .9]], np.float32),
        mat_metallic=np.array([0, 0, 0, 0, 1], np.float32),
        mat_roughness=np.array([1, 1, 1, 1, .05], np.float32),
        mat_emission=np.array([[0, 0, 0], [0, 0, 0], [0, 0, 0], [8, 8, 8], [0, 0, 0]], np.float32),
        light_type=np.array([LIGHT_POINT], np.uint8),
        light_pos=np.array([[0, 1.9, 0]], np.float32),
        light_color=np.array([[1, 1, 1]], np.float32),
        light_power=np.array([20], np.float32),
        cam_origin=np.array([0, 1, 3.4], np.float32),
        cam_forward=np.array([0, 0, -1], np.float32),
        cam_up=np.array([0, 1, 0], np.float32),
        cam_fov_y=40.0,
    )
