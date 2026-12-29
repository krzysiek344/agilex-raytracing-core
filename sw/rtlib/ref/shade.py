"""Simple shader of the first image, integers only (rtl/shade/shade.sv):
color = material color * brightness, brightness depends only on the triangle normal."""
import numpy as np

SKY_COLOR = (0x6C, 0x7B, 0x94)      # render.py: SKY after gamma


def material_table(scene):
    """Material colors as sRGB bytes, the same numbers as MATERIAL_COLOR in shade.sv."""
    return np.round(255 * np.clip(scene.mat_color, 0, 1) ** (1 / 2.2)).astype(int)


def brightness(u, v):
    """1 - |x|/2 - |y|/4 in 1/64 units. u, v: octahedral normal, 16 bit words (signed Q1.15)."""
    au, av = (0x10000 - w if w & 0x8000 else w for w in (u, v))
    ax, ay = (0x8000 - av, 0x8000 - au) if au + av > 0x8000 else (au, av)     # z < 0 is folded
    return (0x8000 - (ax >> 1) - (ay >> 2)) >> 9


def shade_hit(attr_word, materials):
    """Attribute word of the hit triangle -> (r, g, b) bytes."""
    b = brightness((attr_word >> 8) & 0xFFFF, (attr_word >> 24) & 0xFFFF)
    return tuple(int(c) * b >> 6 for c in materials[attr_word & 0xFF])


def rgb565(rgb):
    r, g, b = rgb
    return (r >> 3) << 11 | (g >> 2) << 5 | b >> 3
