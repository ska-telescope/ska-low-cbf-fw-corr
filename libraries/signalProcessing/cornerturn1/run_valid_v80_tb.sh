#!/bin/bash
# run_valid_v80_tb.sh
#
# Standalone xsim run of corr_ct1_valid_v80_tb (no Vivado project needed).
# Usage: run_valid_v80_tb.sh [work_dir]     (default work_dir = ./build/valid_v80_tb under the repo root)

set -e
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GITREPO="$(cd "$SCRIPT_DIR/../../.." && pwd)"
WORK="${1:-$GITREPO/build/valid_v80_tb}"

# Use whichever Vivado is already on the PATH, else fall back to the version used by the other scripts.
if ! command -v xvhdl >/dev/null; then
    source /tools/Xilinx/2025.1/Vitis/settings64.sh
fi

mkdir -p "$WORK"
cd "$WORK"
xvhdl --2008 "$SCRIPT_DIR/corr_ct1_valid_v80.vhd" "$SCRIPT_DIR/corr_ct1_valid_v80_tb.vhd"
xelab -L xpm -debug off -s valid_v80_tb work.corr_ct1_valid_v80_tb
xsim valid_v80_tb -runall 2>&1 | tee valid_v80_tb.log
echo
grep -E "ERROR|OBSERVATION|INFO|SUMMARY|TEST (PASSED|FAILED)" valid_v80_tb.log || true
