#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
ulimit -c 0
here=$(cd "$(dirname "$0")";pwd)
tree=$(realpath "$1")
ref=$(realpath "$2")
test "$4" = original || test "$4" = project
mkdir "$3"
cd "$3"
python3 -B "$here/prepare.py" "$tree" "$ref" "$4"
glue="$tree/glue"
files=("$glue/fb_queue.sv" "$glue/psram_phy.sv" "$glue/vdp1fb_ext.sv"
       "$tree/rtl/Saturn/VDP1/VDP1_pkg.sv" VDP1.sv "$ref/model.sv" test.sv drive.cpp)
if [[ $4 == project ]];then files+=("$here/row_walk.sv" "$here/row_shape.sv");fi
sha256sum "${files[@]}" *.bin defines.f >inputs.sha256
verilator --assert -Wno-fatal -Wno-PINMISSING --cc --exe --build -j 1 --threads 1 -f defines.f \
    --top-module draw -CFLAGS '-std=c++17 -O2' "${files[@]}" >build.log 2>&1 || {
        grep -E '(%Error|error:)' build.log|head -7;exit 1; }
sha256sum --quiet -c inputs.sha256
obj_dir/Vdraw >runs.csv 2>run.log || { tail -6 run.log;tail -4 runs.csv;exit 1; }
tail -3 runs.csv
sha256sum --quiet -c inputs.sha256
