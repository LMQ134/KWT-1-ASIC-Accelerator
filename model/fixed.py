"""Bit-exact integer model. No floating-point hardware computation is assumed."""
import numpy as np

M, K, N = 99, 64, 256

def round_shift_sat(value, shift):
    if not 0 <= shift <= 31:
        raise ValueError('shift must be in [0,31]')
    v = np.asarray(value, dtype=np.int64)
    if np.any(v < -(1 << 47)) or np.any(v >= 1 << 47):
        raise OverflowError('48-bit accumulator range exceeded')
    mag = np.abs(v)
    q = mag if shift == 0 else (mag + (1 << (shift - 1))) >> shift
    return np.clip(np.where(v < 0, -q, q), -32768, 32767).astype(np.int16)

def linear(x, w, bias, shift):
    x, w, bias = np.asarray(x), np.asarray(w), np.asarray(bias)
    if x.shape != (M, K) or w.shape != (K, N) or bias.shape != (N,):
        raise ValueError('expected X[99,64], W[64,256], bias[256]')
    for a, bits in ((x,16),(w,16),(bias,32)):
        if not np.issubdtype(a.dtype,np.integer) or np.any(a < -(1 << (bits-1))) or np.any(a >= (1 << (bits-1))):
            raise ValueError(f'expected signed int{bits} values')
    return round_shift_sat(x.astype(np.int64) @ w.astype(np.int64) + bias, shift)

def quantize(a, frac, bits):
    a = np.asarray(a, dtype=np.float64)
    if not np.isfinite(a).all():
        raise ValueError('non-finite input')
    scaled = np.ldexp(a, frac)
    rounded = np.copysign(np.floor(np.abs(scaled) + .5), scaled)
    if not np.isfinite(rounded).all():
        raise OverflowError('quantization scale overflow')
    return np.clip(rounded, -(1 << (bits-1)), (1 << (bits-1))-1).astype(np.int64)

def choose_frac(a, bits=16):
    peak = float(np.max(np.abs(a)))
    if not np.isfinite(peak):
        raise ValueError('non-finite calibration data')
    return 15 if peak == 0 else min(24, int(np.floor(np.log2(((1 << (bits-1))-1) / peak))))

def nrmse(actual, reference):
    actual, reference = np.asarray(actual,np.float64),np.asarray(reference,np.float64)
    if actual.shape != reference.shape or not np.isfinite(actual).all() or not np.isfinite(reference).all():
        raise ValueError('shape mismatch or non-finite result')
    return float(np.sqrt(np.mean((actual-reference)**2)) / max(float(np.sqrt(np.mean(reference**2))), 1e-8))

def write_hex(path, values, bits=16):
    mask=(1 << bits)-1
    path.write_text(''.join(f'{int(v)&mask:0{bits//4}x}\n' for v in np.asarray(values).flat),encoding='ascii')
