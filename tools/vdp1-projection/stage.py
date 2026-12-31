#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Create a separate project. No writes to the input tree or card."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import sys

from connect import here, once, profile, connect

core = Path('dist/Cores/akoaysigod.Saturn')
system = Path('src/fpga')
options = [(0, 'Off'), (1, 'Horizontal edges'), (3, 'Opaque only'), (2, 'Include keyed')]


def replace(path, anchor, new):
    path.write_text(once(path.read_text(), anchor, new))


def settings(text):
    text = once(
        text,
        '//   0x80000000',
        '//   0x80000044  W  VDP1 perspective, two bits. See tools/vdp1-projection.\n//   0x80000000',
    )
    text = once(
        text,
        'module pk_settings (',
        """module pk_settings (
    output reg [1:0] project_rows = 2'd0,  // sampled at the start of an edge pair""",
    )
    text = once(
        text,
        'wire [7:0] v =',
        """reg [1:0] r_rows = 2'd0;
    wire [7:0] v =""",
    )
    text = once(
        text,
        'case (bridge_addr[7:2])',
        """case (bridge_addr[7:2])
            6'h11: r_rows <= v[1:0] | bridge_wr_data[9:8] | bridge_wr_data[17:16];""",
    )
    # Keep every original bit position in both the trim and full builds.
    video = 'blend_low' in text
    assert text.count('$high(s1)') == (3 if video else 0)
    text = text.replace('$high(s1)', '($high(s1)-2)')
    widths = [int(x) for x in re.findall(r'localparam \[(\d+):0\] S_INIT =', text)]
    assert widths == ([29, 24] if video else [24, 19])
    for w in widths:
        text = once(text, f'localparam [{w}:0] S_INIT = {{', f"localparam [{w + 2}:0] S_INIT = {{2'd0, ")
        text = once(text, f'reg [{w}:0] s0 = S_INIT, s1 = S_INIT;', f'reg [{w + 2}:0] s0 = S_INIT, s1 = S_INIT;')
    assert text.count('s0 <= {') == 2
    text = text.replace('s0 <= {', 's0 <= {r_rows, ')
    return once(
        text,
        'wire [2:0] s_region =',
        """// Same quasi-static two-flop crossing as the existing settings. Wait
    // for two matching synchronized samples before changing the mode.
    wire [1:0] rows_sync = s1[$high(s1) -: 2];
    reg [1:0] rows_prior = 2'd0;
    always @(posedge clk_sys) begin
        rows_prior <= rows_sync;
        if (rows_sync == rows_prior) project_rows <= rows_prior;
    end

    wire [2:0] s_region =""",
    )


def patch(dst):
    fpga = dst / system
    version = profile(fpga)
    p = fpga / 'pocket_rtl/pk_settings.sv'
    p.write_text(settings(p.read_text()))
    p = fpga / 'pocket_rtl/saturn_top.sv'
    replace(
        p,
        'pk_settings iset (',
        '''wire [1:0] set_rows;
    pk_settings iset (
        .project_rows(set_rows),''',
    )
    replace(p, '.FAST(set_fast),', '.PROJECT_ROWS(set_rows),\n\t\t.FAST(set_fast),')
    sat = fpga / 'rtl/Saturn'
    p = sat / 'Saturn.sv'
    replace(p, 'input              FAST,', 'input      [ 1:0]  PROJECT_ROWS,\n\tinput              FAST,')
    replace(p, '.FAST(FAST),', '.PROJECT_ROWS(PROJECT_ROWS),\n\t\t.FAST(FAST),')
    p = sat / 'VDP1/VDP1.sv'
    p.write_text(connect(p.read_text(), True, diagnostics=False))
    # Maintain the existing qip file order. Keep the firmware untouched.
    add = ''
    anchor = 'set_global_assignment -name SYSTEMVERILOG_FILE [file join $::quartus(qip_path) VDP1/VDP1.sv ]'
    for name in ('row_shape.sv', 'row_walk.sv'):
        shutil.copyfile(here / name, sat / 'VDP1' / name)
        add += anchor.replace('VDP1.sv', name) + '\n'
    replace(sat / 'Saturn.qip', anchor, add + anchor)
    p = dst / core / 'interact.json'
    data = json.loads(p.read_bytes())
    variables = data['interact']['variables']
    assert not any(v['id'] == 12 or int(v['address'], 0) & 0xFFFFFFFC == 0x80000044 for v in variables)
    variables.append(
        dict(
            name='VDP1 perspective',
            id=12,
            type='list',
            enabled=True,
            persist=True,
            writeonly=True,
            address='0x80000044',
            defaultval=0,
            options=[dict(value=n, name=t) for n, t in options],
        )
    )
    p.write_text(json.dumps(data, indent=4) + '\n')
    return version


def main():
    if not __debug__:
        sys.exit('Enable Python assertions')
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('repository', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    root = args.repository.resolve(strict=True)
    dst = args.output.resolve()
    if dst.is_relative_to(root):
        parser.error('Choose a fresh directory outside the source checkout')
    profile(root / system)
    dst.mkdir(parents=True, exist_ok=False)
    # A checkout may already contain a build of the unmodified core.
    generated = shutil.ignore_patterns('db', 'incremental_db', 'output_files', '*.qws')
    shutil.copytree(root / 'src', dst / 'src', ignore=generated)
    (dst / core).mkdir(parents=True)
    shutil.copyfile(root / core / 'interact.json', dst / core / 'interact.json')
    version = patch(dst)
    files = sorted(p for p in dst.rglob('*') if p.is_file())
    (dst / 'inputs.sha256').write_text(
        ''.join(f'{hashlib.sha256(p.read_bytes()).hexdigest()}  {p.relative_to(dst)}\n' for p in files)
    )
    print('Prepared', version, 'projection project with', len(files), 'inputs in', dst)


if __name__ == '__main__':
    main()
