#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
dir=$(cd "$(dirname "$0")";pwd)
mkdir "$1"
cd "$1"
src=("$dir/row_shape.sv" "$dir/shape.cpp")
sha256sum "${src[@]}" >sources
verilator --lint-only -Wall "$dir/row_shape.sv"
verilator --cc --exe --build -j 1 -Wall --top-module row_shape "${src[@]}" >build.log 2>&1 || { tail -12 build.log;exit 1; }
obj_dir/Vrow_shape
sha256sum --quiet -c sources
