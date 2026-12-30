#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# Unified Lint & Simulation Runner for `systolic-ai-accel`
# Supports: VCS (`SIM=vcs`), Verilator (`SIM=verilator`), Icarus (`SIM=iverilog`)
# Targets : `TB=tb_ai_accel_top` (default) | `tb_systolic_array` | `tb_async_fifo`
# Usage   : ./sim/run_sim.sh [lint|sim]
# -----------------------------------------------------------------------------
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

MODE="${1:-sim}"
SIM="${SIM:-verilator}"
TB="${TB:-tb_ai_accel_top}"
PYTHON="${PYTHON:-python3}"   # Golden model needs Python >= 3.7
BUILD_DIR="$ROOT_DIR/sim/build_${SIM}_${TB}"
mkdir -p "$BUILD_DIR"

# 1. Regenerate deterministic Golden Model hex vectors
"$PYTHON" model/golden_model.py --self-test --out-dir model/vectors

if [[ "$MODE" == "lint" ]]; then
    echo "[INFO] Running RTL Lint with $SIM..."
    if command -v verilator >/dev/null 2>&1; then
        verilator --lint-only -Wall -Wno-DECLFILENAME \
            --top-module ai_accel_top -f sim/filelist.f
        echo "[PASS] Verilator lint clean."
    elif command -v slang >/dev/null 2>&1; then
        slang -Weverything --ignore-unknown-modules --top ai_accel_top -f sim/filelist.f
        echo "[PASS] Slang elaboration lint clean."
    else
        echo "[ERROR] Neither verilator nor slang found on PATH." >&2
        exit 1
    fi
    exit 0
fi

echo "[INFO] Running simulation: SIM=$SIM TB=$TB"
case "$SIM" in
    vcs)
        vcs -full64 -sverilog -timescale=1ns/1ps -debug_access+all \
            -top "$TB" -f sim/filelist.f "tb/${TB}.sv" \
            -o "$BUILD_DIR/simv" -l "$BUILD_DIR/compile.log"
        "$BUILD_DIR/simv" +DUMP_VCD -l "$BUILD_DIR/sim.log"
        ;;
    verilator)
        # -Wno-fatal: keep -Wall diagnostics visible but don't block the sim
        # build on style warnings (strict checking lives in `make lint`).
        verilator --binary --timing -Wall -Wno-fatal -Wno-DECLFILENAME -Wno-UNUSEDSIGNAL \
            --trace --Mdir "$BUILD_DIR" --top-module "$TB" \
            -f sim/filelist.f "tb/${TB}.sv" -o "V${TB}"
        "$BUILD_DIR/V${TB}" +DUMP_VCD
        ;;
    iverilog)
        iverilog -g2012 -s "$TB" -o "$BUILD_DIR/${TB}.vvp" \
            $(grep -v '^//' sim/filelist.f) "tb/${TB}.sv"
        vvp "$BUILD_DIR/${TB}.vvp" +DUMP_VCD
        ;;
    *)
        echo "[ERROR] Unsupported SIM=$SIM (choose vcs, verilator, or iverilog)" >&2
        exit 1
        ;;
esac
