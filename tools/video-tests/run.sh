#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -Eeuo pipefail
exec 3>&2

here=$(cd "$(dirname "$0")" && pwd)
rtl=$(cd "$here/../../src/fpga" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/saturn-video.XXXXXXXX")
work=$(cd "$work" && pwd)
export TMPDIR="$work" GIT_NO_LAZY_FETCH=1 GIT_ALLOW_PROTOCOL=
trap 'if [[ ${KEEP:-0} == 1 ]]; then echo "Logs and builds in $work"; else rm -rf "$work"; fi' EXIT

settings() {
    local variant
    local -a opts
    for variant in release nodebug debug; do
        opts=(-DA7_FIX -DA7D_VSIG)
        if [[ $variant != debug ]]; then opts+=(-DA8_TRIM); fi
        if [[ $variant != nodebug ]]; then opts+=(-DA6_DBG); fi
        iverilog -g2012 "${opts[@]}" -s tb_settings -o test.vvp \
            "$rtl/pocket_rtl/pk_settings.sv" original.sv "$here/tb_settings.sv"
        vvp test.vvp | tee "$variant.log"
        grep -q '^PASS settings, 1175 writes' "$variant.log"
    done
}

simulate() {
    local test=$1
    mkdir "$work/$test"
    cd "$work/$test"
    python3 -B "$here/prepare.py" "$test"
    local -a flags=(--binary --timing -j 2)
    case "$test" in
        settings) settings ;;
        fetch)
            python3 -B "$here/fetch/check.py" "$rtl" --original original.sv ;;
        display)
            verilator "${flags[@]}" --top-module tb_blend -DA6_DBG -DA7_FIX -DA7D_VSIG -DA8_TRIM \
                stock.sv "$rtl/glue/av_video.sv" "$here/tb_blend.sv"
            obj_dir/Vtb_blend ;;
        color)
            verilator "${flags[@]}" --top-module color -Wno-fatal color.sv
            obj_dir/Vcolor ;;
        stock|vdp1)
            local -a extra=()
            if [[ $test == vdp1 ]]; then extra=(-CFLAGS -DCHECK_FORMAT "$here/draw.cpp"); fi
            verilator --cc --exe --build -j 2 --top-module VDP1 -Wno-fatal -f defines.f \
                -CFLAGS -std=c++17 VDP1_pkg.sv VDP1.sv "$here/vdp1.cpp" "${extra[@]}"
            obj_dir/VVDP1
            if [[ $test == vdp1 ]]; then
                cmp "$work/stock/original.trace" original.trace
                echo "PASS unchanged VDP1 control traces"
            fi ;;
        origin)
            verilator "${flags[@]}" --top-module tb_origin -f defines.f -Wno-fatal \
                -Wno-PINMISSING -Wno-WIDTHEXPAND -Wno-WIDTHTRUNC \
                "$rtl/rtl/Saturn/VDP2/VDP2_pkg.sv" VDP2.sv "$here/tb_origin.sv"
            obj_dir/Vtb_origin ;;
    esac
}

case ${1:-all} in
    all) tests=(settings display color stock vdp1 origin fetch) ;;
    vdp1) tests=(stock vdp1) ;;
    settings|display|color|origin|fetch) tests=("$1") ;;
    *) echo "Usage: $0 [settings|display|color|vdp1|origin|fetch]" >&2; exit 2 ;;
esac
for test in "${tests[@]}"; do
    echo "Running $test"
    log="$work/$test.log"
    trap 'tail -40 "$log" >&3' ERR
    simulate "$test" >"$log" 2>&1
    grep '^PASS' "$log"
    trap - ERR
done
