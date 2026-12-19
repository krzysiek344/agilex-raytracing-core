"""FP32 operations as done by the hardware (future fp_fma, fp_rcp)."""
import numpy as np
from ..format import bits, from_bits

f32 = np.float32


def fma32(a, b, c):
    # One rounding to float32 (product of two float32 values is exact in float64).
    return (np.float64(a) * np.float64(b) + np.float64(c)).astype(np.float32)


def rcp32(x):
    return (np.float32(1.0) / np.float32(x)).astype(np.float32)


def trunc20(x):
    # Stack t_near: sign, exponent and 11 mantissa bits (truncation, never grows).
    return from_bits(bits(x) & 0xFFFFF000)
