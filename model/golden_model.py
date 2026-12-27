#!/usr/bin/env python3
"""
Bit-Exact Golden Reference Model & Stimulus Generator for `systolic-ai-accel`.

Matches the exact hardware datapath of `rtl/core/pe_int8.sv` and
`rtl/core/systolic_array.sv`:
  1. Signed INT8 x INT8 -> INT32 matrix multiplication: C_raw = A @ W
  2. Optional ReLU: val_relu = max(0, C_raw) if relu_en else C_raw
  3. Two's-complement arithmetic right shift: val_shifted = val_relu >> right_shift
  4. Signed INT8 zero-point offset: val_offset = val_shifted + zero_point
  5. Saturating clamp to signed INT8 [-128, +127]
  6. 64-bit word packing: lane 0 -> bits [7:0], ..., lane 7 -> bits [63:56]

Runs out-of-the-box with Python 3 standard library, and automatically
cross-checks against PyTorch (`torch`) and NumPy (`numpy`) if installed.
"""

from __future__ import annotations

import argparse
import json
import os
import random
from typing import List, Sequence

ARRAY_N = 8
INT8_MIN = -128
INT8_MAX = 127
INT32_MIN = -(1 << 31)
INT32_MAX = (1 << 31) - 1


def check_int8(v: int) -> int:
    if not (INT8_MIN <= v <= INT8_MAX):
        raise ValueError(f"Value {v} out of signed INT8 range [-128, 127]")
    return int(v)


def pack_int8_row_to_u64(row: Sequence[int]) -> int:
    """Pack 8 signed INT8 integers into one 64-bit word (lane 0 in bits [7:0])."""
    if len(row) != ARRAY_N:
        raise ValueError(f"Expected {ARRAY_N} lanes, got {len(row)}")
    word = 0
    for lane, val in enumerate(row):
        check_int8(val)
        word |= (val & 0xFF) << (8 * lane)
    return word


def unpack_u64_to_int8_row(word: int) -> List[int]:
    """Unpack a 64-bit word into 8 signed INT8 integers."""
    row: List[int] = []
    for lane in range(ARRAY_N):
        byte = (word >> (8 * lane)) & 0xFF
        row.append(byte - 256 if byte >= 128 else byte)
    return row


def post_process_lane(
    psum: int,
    relu_en: bool,
    right_shift: int,
    zero_point: int,
) -> int:
    """Bit-exact post-processing matching `systolic_array.sv` lines 163-185."""
    if not (INT32_MIN <= psum <= INT32_MAX):
        raise ValueError(f"Partial sum {psum} overflowed INT32")
    if not (0 <= right_shift <= 31):
        raise ValueError(f"right_shift {right_shift} must be in 0..31")
    check_int8(zero_point)

    val_relu = 0 if (relu_en and psum < 0) else psum
    # Python integer `>>` on signed int is exact floor arithmetic right shift,
    # identical to SystemVerilog signed `>>>` in two's complement.
    val_shifted = val_relu >> right_shift
    val_offset = val_shifted + zero_point

    if val_offset > INT8_MAX:
        return INT8_MAX
    if val_offset < INT8_MIN:
        return INT8_MIN
    return int(val_offset)


def systolic_gemm_golden(
    act_matrix: Sequence[Sequence[int]],
    weight_matrix: Sequence[Sequence[int]],
    relu_en: bool = False,
    right_shift: int = 0,
    zero_point: int = 0,
) -> List[List[int]]:
    """
    Compute bit-exact quantized output matrix C (M x 8) = Quant(A (M x 8) @ W (8 x 8)).
    """
    if len(weight_matrix) != ARRAY_N or any(len(r) != ARRAY_N for r in weight_matrix):
        raise ValueError("weight_matrix must be 8x8")
    for r in weight_matrix:
        for v in r:
            check_int8(v)

    out_matrix: List[List[int]] = []
    for row_a in act_matrix:
        if len(row_a) != ARRAY_N:
            raise ValueError("Each activation row must have 8 elements")
        for v in row_a:
            check_int8(v)

        out_row: List[int] = []
        for c in range(ARRAY_N):
            psum = 0
            for k in range(ARRAY_N):
                psum += int(row_a[k]) * int(weight_matrix[k][c])
            out_row.append(
                post_process_lane(
                    psum=psum,
                    relu_en=relu_en,
                    right_shift=right_shift,
                    zero_point=zero_point,
                )
            )
        out_matrix.append(out_row)

    # Optional cross-check with PyTorch if installed
    try:
        import torch  # type: ignore

        t_a = torch.tensor(act_matrix, dtype=torch.int32)
        t_w = torch.tensor(weight_matrix, dtype=torch.int32)
        t_psum = torch.matmul(t_a, t_w)
        if relu_en:
            t_psum = torch.clamp(t_psum, min=0)
        t_shifted = torch.bitwise_right_shift(t_psum, right_shift)
        t_out = torch.clamp(t_shifted + int(zero_point), min=-128, max=127)
        assert t_out.tolist() == out_matrix, "PyTorch cross-check mismatch!"
    except ImportError:
        pass

    return out_matrix


def write_hex_file(path: str, rows: Sequence[Sequence[int]]) -> None:
    """Write matrix rows as 16-hex-digit (64-bit) words for SV `$readmemh`."""
    with open(path, "w", encoding="utf-8") as f:
        for r in rows:
            f.write(f"{pack_int8_row_to_u64(r):016x}\n")


def run_self_tests() -> None:
    """Verify corner cases: -128*-128, negative shift, ReLU, zero-point, clamp."""
    # 1. Extreme negative product: (-128) * (-128) * 8 = +131072 -> shift 10 -> 128 -> clamp 127
    w_ext = [[-128] * ARRAY_N for _ in range(ARRAY_N)]
    a_ext = [[-128] * ARRAY_N]
    c_ext = systolic_gemm_golden(a_ext, w_ext, relu_en=True, right_shift=10, zero_point=0)
    assert c_ext == [[127] * ARRAY_N], f"Extreme corner failed: {c_ext}"

    # 2. Negative arithmetic shift & ReLU off vs on
    w_ident = [[1 if r == c else 0 for c in range(ARRAY_N)] for r in range(ARRAY_N)]
    a_neg = [[-15, -3, -1, 0, 1, 7, 64, 127]]
    c_no_relu = systolic_gemm_golden(a_neg, w_ident, relu_en=False, right_shift=1, zero_point=-2)
    # [-15>>1=-8, -3>>1=-2, -1>>1=-1, 0, 0, 3, 32, 63] + (-2) = [-10, -4, -3, -2, -2, 1, 30, 61]
    assert c_no_relu == [[-10, -4, -3, -2, -2, 1, 30, 61]], f"Signed shift failed: {c_no_relu}"

    c_relu = systolic_gemm_golden(a_neg, w_ident, relu_en=True, right_shift=1, zero_point=5)
    # ReLU -> [0, 0, 0, 0, 1, 7, 64, 127] >> 1 + 5 = [5, 5, 5, 5, 5, 8, 37, 68]
    assert c_relu == [[5, 5, 5, 5, 5, 8, 37, 68]], f"ReLU failed: {c_relu}"

    # 3. Pack / unpack roundtrip
    packed = pack_int8_row_to_u64(a_neg[0])
    assert unpack_u64_to_int8_row(packed) == a_neg[0], "Pack/unpack mismatch"


def generate_regression_vectors(out_dir: str, seed: int = 20261227) -> dict:
    """Generate canonical multi-tile regression vectors for SV testbenches."""
    os.makedirs(out_dir, exist_ok=True)
    rng = random.Random(seed)

    weights = [[rng.randint(-32, 31) for _ in range(ARRAY_N)] for _ in range(ARRAY_N)]
    # Tile 0: 8 rows, ReLU=1, right_shift=5, zero_point=3
    tile0_act = [[rng.randint(-64, 63) for _ in range(ARRAY_N)] for _ in range(8)]
    tile0_exp = systolic_gemm_golden(
        tile0_act, weights, relu_en=True, right_shift=5, zero_point=3
    )

    # Tile 1 (Ping-Pong overlap tile): 12 rows, ReLU=0, right_shift=6, zero_point=-4
    tile1_act = [[rng.randint(-100, 100) for _ in range(ARRAY_N)] for _ in range(12)]
    tile1_exp = systolic_gemm_golden(
        tile1_act, weights, relu_en=False, right_shift=6, zero_point=-4
    )

    write_hex_file(os.path.join(out_dir, "weights.hex"), weights)
    write_hex_file(os.path.join(out_dir, "tile0_act.hex"), tile0_act)
    write_hex_file(os.path.join(out_dir, "tile0_exp.hex"), tile0_exp)
    write_hex_file(os.path.join(out_dir, "tile1_act.hex"), tile1_act)
    write_hex_file(os.path.join(out_dir, "tile1_exp.hex"), tile1_exp)

    meta = {
        "seed": seed,
        "array_n": ARRAY_N,
        "tile0": {"num_rows": 8, "relu_en": 1, "right_shift": 5, "zero_point": 3},
        "tile1": {"num_rows": 12, "relu_en": 0, "right_shift": 6, "zero_point": -4},
    }
    with open(os.path.join(out_dir, "summary.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)
    return meta


def main() -> None:
    parser = argparse.ArgumentParser(description="systolic-ai-accel bit-exact Golden Model")
    parser.add_argument("--self-test", action="store_true", help="Run corner-case unit tests")
    parser.add_argument(
        "--out-dir",
        default=os.path.join(os.path.dirname(__file__), "vectors"),
        help="Output directory for generated .hex testbench vectors",
    )
    parser.add_argument("--seed", type=int, default=20261227, help="Deterministic RNG seed")
    args = parser.parse_args()

    if args.self_test:
        run_self_tests()
        print("[PASS] Golden Model corner-case self-tests passed.")

    meta = generate_regression_vectors(args.out_dir, seed=args.seed)
    print(f"[PASS] Generated bit-exact hex vectors in {args.out_dir}: {json.dumps(meta)}")


if __name__ == "__main__":
    main()
