#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
set -euo pipefail
p=$(cd "$(dirname "$0")";pwd)
mkdir "$1"
cd "$1"
cp "$p"/{projection_top,row_shape,row_walk}.sv .
echo 'PROJECT_REVISION = "row"' >row.qpf
cat >row.qsf <<'EOF'
set_global_assignment -name FAMILY "Cyclone V"
set_global_assignment -name DEVICE 5CEBA4F23C8
set_global_assignment -name TOP_LEVEL_ENTITY projection_top
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name NUM_PARALLEL_PROCESSORS 1
set_global_assignment -name SEED 5
set_global_assignment -name OPTIMIZATION_TECHNIQUE "AREA"
set_global_assignment -name AUTO_RESOURCE_SHARING ON
set_global_assignment -name ALM_REGISTER_PACKING_EFFORT HIGH
set_global_assignment -name ROUTER_TIMING_OPTIMIZATION_LEVEL MAXIMUM
set_global_assignment -name FITTER_EFFORT "STANDARD FIT"
set_global_assignment -name SDC_FILE row.sdc
set_global_assignment -name SYSTEMVERILOG_FILE row_shape.sv
set_global_assignment -name SYSTEMVERILOG_FILE row_walk.sv
set_global_assignment -name SYSTEMVERILOG_FILE projection_top.sv
EOF
for pin in reset_n ce kill capture_left capture_right prepare measuring candidate opaque take last flip active ready;do
    echo "set_instance_assignment -name VIRTUAL_PIN ON -to $pin" >>row.qsf
done
for pin in slot:5 mode:2 ax:13 ay:13 bx:13 by:13 cx:13 cy:13 dx:13 dy:13 intervals:13 edge_x:13 edge_y:13 first_offset:14 texture_last:8 stride:6 row_index:8 offset:14;do
    for ((i=0;i<${pin#*:};i++));do
        echo "set_instance_assignment -name VIRTUAL_PIN ON -to ${pin%:*}[$i]" >>row.qsf
    done
done
test "$(grep -c VIRTUAL_PIN row.qsf)" = 214
printf 'create_clock -name clk -period 17.450 [get_ports clk]\nderive_clock_uncertainty\n' >row.sdc
sha256sum *.sv row.sdc row.qpf row.qsf >model.sha256
for step in map fit sta;do
    opts=()
    if [[ "$step" != sta ]];then opts=(--read_settings_files=on --write_settings_files=off);fi
    "quartus_$step" "${opts[@]}" row -c row >"$step.log" 2>&1 || { tail -15 "$step.log";exit 1; }
    sha256sum --quiet -c model.sha256
done
if grep -q 'Ignored assignment VIRTUAL_PIN' map.log fit.log;then exit 1;fi
grep -E 'Status|ALMs|Total pins|virtual pins|Total registers|RAM Blocks|DSP Blocks' output_files/row.fit.summary
sha256sum output_files/row.{sta,fit}.summary >>model.sha256
grep -E 'Slack|Model' output_files/row.sta.summary
python3 -B - <<'PY'
from pathlib import Path
import re

text = Path('output_files/row.sta.summary').read_text()
rows = re.findall(
    r"Type\s+: (.+?) Model (Setup|Hold|Minimum Pulse Width) 'clk'\s+"
    r"Slack\s+: (-?[0-9.]+)\s+TNS\s+: (-?[0-9.]+)", text)
corners = {corner for corner, *_ in rows}
expected = {(corner, kind) for corner in corners for kind in ('Setup', 'Hold', 'Minimum Pulse Width')}
if len(corners) != 4 or len(rows) != 12 or {(r[0], r[1]) for r in rows} != expected:
    raise SystemExit('Incomplete timing summary')
if not all(float(slack) >= 0 and float(tns) == 0 for _, _, slack, tns in rows):
    raise SystemExit('Timing failed')
print('PASS four corners on the isolated row circuits')
PY
