#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run in a normal checkout. Supply a path to the old wr_queue.sv for a shallow clone.
set -euo pipefail
umask 077
ulimit -c 0
src=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$src/../.." && pwd)
old=5b10b9187c8c81df6da6cbf4a8159f89550df54e
queue=src/fpga/glue/wr_queue.sv
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
if [[ $# == 0 ]]; then
    git -C "$root" show "$old:$queue" >"$tmp/stock.sv"
elif [[ $# == 1 ]]; then
    cp "$1" "$tmp/stock.sv"
else
    echo "Usage: $0 [original wr_queue.sv]" >&2
    exit 2
fi
cp "$root/$queue" "$tmp/candidate.sv"
cp "$src"/{bench.sv,check.cpp} "$tmp/"
cd "$tmp"
export PYTHONDONTWRITEBYTECODE=1
for flag in '' '-DFRESH_VBUSY=1'; do
    for version in stock candidate; do
        verilator -E -P $flag "$version.sv" >"$version.pp"
    done
    cmp stock.pp candidate.pp
done
echo 'PASS fallback implementation unchanged with and without FRESH_VBUSY'
python3 -B "$src/prove.py"
python3 -B "$src/controls.py"
sed 's/^module wr_queue #(/module wr_queue_factored #(/' candidate.sv >factored.sv
verilator --cc --exe --build --threads 1 -j 1 --top-module bench --Mdir obj \
    -DFRESH_WRQ_LENRAM=1 -DFRESH_VBUSY=1 -CFLAGS "-std=c++17" \
    stock.sv factored.sv bench.sv check.cpp >build.log 2>&1 || { tail -20 build.log; exit 1; }
obj/Vbench
