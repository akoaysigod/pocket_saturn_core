#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# run.sh PREPARED_SRC_FPGA [ALTERNATE_VDP1FB_EXT.SV] [DEFINE=VALUE ...]
set -euo pipefail
umask 077
here=$(cd "$(dirname "$0")" && pwd)
root=$(realpath -e "${1:?Supply a prepared src/fpga directory}")
shift
glue=$(realpath -e "${GLUE:-$root/glue}")
ext=$(realpath -e "${1:-$glue/vdp1fb_ext.sv}")
if (($#)); then shift; fi
name=${OUT:-run}
[[ "$name" =~ ^[A-Za-z0-9_-]+$ ]] || { echo "OUT must be a simple name"; exit 1; }
out=${WORKDIR:-"$here/work"}
mkdir -p "$out/$name"
cd "$out/$name"
ulimit -c 0
export TMPDIR=$PWD CCACHE_DISABLE=1
grep -Eq "^[[:space:]]*vdp1fb_ext.*PS_BWC\\(1'b1\\)" "$root/pocket_rtl/saturn_top.sv"
sed -nE 's/^set_global_assignment -name VERILOG_MACRO "([A-Za-z0-9_=]+)"[[:space:]]*$/-D\1/p' "$root/ap_core.qsf" >defs.f
test "$(wc -l <defs.f)" -eq "$(grep -c '^set_global_assignment -name VERILOG_MACRO ' "$root/ap_core.qsf")"
for m in VDP1_FB_EXT FB0_PSRAM A6_DBG A7_FIX FRESH_FBRDY FRESH_FBQ_RDATA FRESH_T_PHYFIN FRESH_T_FBFULL FRESH_T_FBBEQ; do
    grep -qx -- "-D$m=1" defs.f || { echo "missing production macro $m"; exit 1; }
done
for opt in "$@"; do
    [[ "$opt" =~ ^[A-Za-z_][A-Za-z_0-9]*(=[A-Za-z_0-9]+)?$ ]] || exit 2
    printf -- '-D%s\n' "$opt" >>defs.f
done
files=("$glue/fb_queue.sv" "$glue/psram_phy.sv" "$ext" "$here/bench_top.sv")
sha256sum defs.f "${files[@]}" "$here/bench.cpp" >inputs
verilator --cc --exe --build -j 1 --threads 1 -Wno-fatal --top-module bench_top \
    -f defs.f -CFLAGS '-O2 -std=c++17' "${files[@]}" "$here/bench.cpp" >compile.log 2>&1 || {
        tail -20 compile.log; exit 1; }
./obj_dir/Vbench_top >metrics.csv 2>run.log || { tail -15 run.log; exit 1; }
sha256sum --quiet -c inputs
cat metrics.csv run.log
