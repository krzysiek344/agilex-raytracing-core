"""Camera ray generation and per-ray precompute (future raygen, ray_prep)."""
import math
import numpy as np
from .fp import f32, fma32, rcp32

D_EPS = f32(2.0 ** -40)       # |d| below this is replaced, so 1/d never becomes inf


def camera(scene, w, h):
    """dir0, dx, dy so that d(x, y) = dir0 + x*dx + y*dy (pixel centres)."""
    fwd = np.asarray(scene.cam_forward, np.float64)
    fwd = fwd / np.linalg.norm(fwd)
    right = np.cross(fwd, scene.cam_up)
    right /= np.linalg.norm(right)
    up = np.cross(right, fwd)
    hh = math.tan(math.radians(scene.cam_fov_y) / 2)
    hw = hh * w / h
    dx = right * (2 * hw / w)
    dy = -up * (2 * hh / h)
    dir0 = fwd - hw * right + hh * up + 0.5 * dx + 0.5 * dy
    return (np.asarray(scene.cam_origin, np.float32), dir0.astype(np.float32),
            dx.astype(np.float32), dy.astype(np.float32))


def raygen(cam, x, y):
    o, dir0, dx, dy = cam
    return o, fma32(f32(x), dx, fma32(f32(y), dy, dir0))


def ray_prep(o, d):
    d = np.where(np.abs(d) < D_EPS, np.where(np.signbit(d), -D_EPS, D_EPS), d).astype(np.float32)
    invd = rcp32(d)
    ood = (-(o.astype(np.float64)) * invd).astype(np.float32)
    octant = (d < 0).astype(int)
    return dict(o=o, d=d, invd=invd, ood=ood, oct=octant)
