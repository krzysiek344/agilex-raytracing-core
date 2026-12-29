"""FP32 operations as done by the hardware (rtl/fp_fma.sv, fp_rcp.sv, fp_rsqrt.sv).

Measured on DE25-Std:
  fp_fma   : Native Floating Point DSP, fp32_mult_add, 1 DSP, latency 5
  fp_rcp   : Floating Point Functions, Reciprocal,       latency 16
  fp_rsqrt : Floating Point Functions, Inv Square Root,  latency 11
"""
import numpy as np
from ..format import bits, from_bits

f32 = np.float32

FMA_FUSED = False
                
FTZ = False     

# hw latencies
LAT_FMA = 5
LAT_RCP = 16
LAT_RSQRT = 11


def ftz(x):
    """Flush denormals to signed zero (only if FTZ is enabled)."""
    if not FTZ:
        return np.float32(x)
    x = np.float32(x)
    b = bits(x)
    if (b & 0x7F800000) == 0:          # exponent == 0 -> zero or denormal
        return from_bits(b & 0x80000000)
    return x


def fma32(a, b, c):
    """a*b + c as fp_fma.sv computes it."""
    a, b, c = ftz(a), ftz(b), ftz(c)
    with np.errstate(all="ignore"):
        if FMA_FUSED:
            # one rounding (a*b of two float32 is exact in float64)
            r = np.float64(a) * np.float64(b) + np.float64(c)
        else:
            # two roundings: product rounded to float32, then sum rounded
            p = np.float32(np.float64(a) * np.float64(b))
            r = np.float64(p) + np.float64(c)
        return ftz(np.float32(r))


def rcp32(x):
    """1/x as fp_rcp.sv (IP may differ from exact result by ~1 ulp)."""
    x = ftz(x)
    with np.errstate(all="ignore"):
        return ftz(np.float32(1.0) / np.float32(x))


def rsqrt32(x):
    """1/sqrt(x) as fp_rsqrt.sv (IP may differ by ~1 ulp). x<0 -> NaN, 0 -> +inf."""
    x = ftz(x)
    with np.errstate(all="ignore"):
        return ftz(np.float32(1.0) / np.sqrt(np.float32(x)))


def ulp_diff(a, b):
    """Distance in ulp between two float32 values (0 = bit-exact).
    NaN vs NaN -> 0, NaN vs number -> large."""
    a, b = np.float32(a), np.float32(b)
    if np.isnan(a) and np.isnan(b):
        return 0
    if np.isnan(a) or np.isnan(b):
        return 1 << 31

    def ordered(x):
        # map float bits to integers that are monotonic in value
        i = bits(x)
        return i if i < 0x80000000 else 0x80000000 - i

    return abs(ordered(a) - ordered(b))


def trunc20(x):
    # Stack t_near: sign, exponent and 11 mantissa bits (truncation, never grows).
    return from_bits(bits(x) & 0xFFFFF000)
