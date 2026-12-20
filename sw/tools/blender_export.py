"""Export the current Blender scene to the rt-core scene format (.npz).

Run inside Blender (needs no extra packages, Blender ships numpy):
  blender -b my_scene.blend --python sw/tools/blender_export.py -- scenes/my.npz [--max-tris 2000]

Exports visible meshes (modifiers applied, triangulated), Principled BSDF materials,
point and sun lights and the active camera. Axes are converted from Blender Z-up to Y-up.
"""
import math
import sys

import bpy
from mathutils import Vector
import numpy as np

LIGHT_POINT, LIGHT_SUN = 0, 1


def to_yup(v):
    return (v[0], v[2], -v[1])


def socket(bsdf, *names, default=None):
    for n in names:
        if n in bsdf.inputs:
            return bsdf.inputs[n].default_value
    return default


def material_params(mat):
    color, metallic, rough, emis = (0.8, 0.8, 0.8), 0.0, 0.5, (0.0, 0.0, 0.0)
    if mat is not None and mat.use_nodes:
        bsdf = next((n for n in mat.node_tree.nodes if n.type == 'BSDF_PRINCIPLED'), None)
        if bsdf is not None:
            color = tuple(socket(bsdf, "Base Color")[:3])
            metallic = float(socket(bsdf, "Metallic", default=0.0))
            rough = float(socket(bsdf, "Roughness", default=0.5))
            ec = socket(bsdf, "Emission Color", "Emission", default=(0, 0, 0, 1))
            es = float(socket(bsdf, "Emission Strength", default=1.0))
            emis = tuple(c * es for c in ec[:3])
    elif mat is not None:
        color = tuple(mat.diffuse_color[:3])
    return color, metallic, rough, emis


def main():
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    if not argv:
        raise SystemExit("usage: blender -b file.blend --python blender_export.py -- out.npz [--max-tris N]")
    out = argv[0]
    max_tris = int(argv[argv.index("--max-tris") + 1]) if "--max-tris" in argv else 0

    scene = bpy.context.scene
    meshes = [o for o in scene.objects if o.type == 'MESH' and o.visible_get()]

    if max_tris:
        dg = bpy.context.evaluated_depsgraph_get()
        total = 0
        for o in meshes:
            m = o.evaluated_get(dg).to_mesh()
            m.calc_loop_triangles()
            total += len(m.loop_triangles)
            o.evaluated_get(dg).to_mesh_clear()
        if total > max_tris:
            ratio = max_tris / total
            print(f"decimating {total} -> ~{max_tris} triangles (ratio {ratio:.3f})")
            for o in meshes:
                mod = o.modifiers.new("rt_decimate", 'DECIMATE')
                mod.ratio = ratio

    dg = bpy.context.evaluated_depsgraph_get()
    mat_index, mats = {}, []
    tris, tri_mat = [], []
    for o in meshes:
        ev = o.evaluated_get(dg)
        m = ev.to_mesh()
        m.calc_loop_triangles()
        mw = o.matrix_world
        verts = [to_yup(mw @ v.co) for v in m.vertices]
        slots = [s.material for s in o.material_slots] or [None]
        for lt in m.loop_triangles:
            mat = slots[lt.material_index] if lt.material_index < len(slots) else None
            key = mat.name if mat else "__default__"
            if key not in mat_index:
                mat_index[key] = len(mats)
                mats.append(material_params(mat))
            tris.append([verts[i] for i in lt.vertices])
            tri_mat.append(mat_index[key])
        ev.to_mesh_clear()
    if len(mats) > 255:
        raise SystemExit("too many materials (max 255)")

    lt_type, lt_pos, lt_col, lt_pow = [], [], [], []
    for o in scene.objects:
        if o.type != 'LIGHT' or not o.visible_get():
            continue
        L = o.data
        if L.type == 'POINT':
            lt_type.append(LIGHT_POINT)
            lt_pos.append(to_yup(o.matrix_world.translation))
        elif L.type == 'SUN':
            lt_type.append(LIGHT_SUN)
            d = o.matrix_world.to_3x3() @ Vector((0, 0, -1))
            lt_pos.append(to_yup(d.normalized()))
        else:
            print(f"skipping light {o.name}: type {L.type} not supported")
            continue
        lt_col.append(tuple(L.color))
        lt_pow.append(float(L.energy))

    cam = scene.camera
    if cam is None:
        raise SystemExit("scene has no active camera")
    cw = cam.matrix_world
    fwd = cw.to_3x3() @ Vector((0, 0, -1))
    up = cw.to_3x3() @ Vector((0, 1, 0))
    aspect = 800 / 600
    fov_x = cam.data.angle                     # sensor fit AUTO: angle of the wider side
    fov_y = 2 * math.atan(math.tan(fov_x / 2) / aspect)

    f32 = np.float32
    np.savez(out,
             tris=np.array(tris, f32).reshape(-1, 3, 3),
             tri_mat=np.array(tri_mat, np.uint8),
             mat_color=np.array([m[0] for m in mats], f32).reshape(-1, 3),
             mat_metallic=np.array([m[1] for m in mats], f32),
             mat_roughness=np.array([m[2] for m in mats], f32),
             mat_emission=np.array([m[3] for m in mats], f32).reshape(-1, 3),
             light_type=np.array(lt_type, np.uint8),
             light_pos=np.array(lt_pos, f32).reshape(-1, 3),
             light_color=np.array(lt_col, f32).reshape(-1, 3),
             light_power=np.array(lt_pow, f32),
             cam_origin=np.array(to_yup(cw.translation), f32),
             cam_forward=np.array(to_yup(fwd.normalized()), f32),
             cam_up=np.array(to_yup(up.normalized()), f32),
             cam_fov_y=f32(math.degrees(fov_y)))
    print(f"exported {len(tris)} triangles, {len(mats)} materials, {len(lt_type)} lights -> {out}")


main()
