# SPDX-License-Identifier: GPL-3.0-or-later
"""Prepare simulation sources in a temporary directory, never in the tree."""
import json
from pathlib import Path
import re
import subprocess
import sys

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
RTL = ROOT / 'src/fpga'
BASE = '5b10b9187c8c81df6da6cbf4a8159f89550df54e'


def source(path, stock=False):
    if stock:
        return subprocess.check_output(
            ['git', '-C', ROOT, 'show', f'{BASE}:{path}'], text=True)
    return (ROOT / path).read_text()


def macros(stock=False):
    qsf = source('src/fpga/ap_core.qsf', stock)
    flags = re.findall(r'^set_global_assignment -name VERILOG_MACRO "([^"]+)"', qsf, re.M)
    if 'VDP1_FB_EXT=1' not in flags:
        raise ValueError('Tests require the external VDP1 framebuffer configuration')
    Path('defines.f').write_text(''.join(f'-D{f}\n' for f in flags))


def settings():
    menu = 'dist/Cores/akoaysigod.Saturn/interact.json'
    prior = json.loads(source(menu, True))['interact']['variables']
    items = json.loads(source(menu))['interact']['variables']
    assert all(v in items for v in prior)
    for key in ('id', 'address'):
        assert len({v[key] for v in items}) == len(items)
    for idx, addr, values in [(8, 0x1c, [0, 1, 3]), (9, 0x2c, [0, 1, 3]), (10, 0x40, [0, 1])]:
        item = next(v for v in items if v['id'] == idx)
        assert int(item['address'], 16) == 0x80000000 + addr and item['defaultval'] == 0
        assert [o['value'] for o in item['options']] == values
    # Verify the interface wiring between the independently simulated blocks.
    top = re.sub(r'\s+', '', (RTL / 'pocket_rtl/saturn_top.sv').read_text())
    sat = re.sub(r'\s+', '', (RTL / 'rtl/Saturn/Saturn.sv').read_text())
    for port in ('.DOT_ORIGIN(dot_origin)', '.dot_origin(dot_origin)',
                 '.TRANSPARENCY(set_transparency)', '.transparency(set_transparency)'):
        assert top.count(port) == 1, port
    for port in ('.blend_low(set_blend)', '.soft_mesh(set_soft)'):
        assert top.count(port) == 2, port
    for port in ('.VOUT_HIGH(FB_HIGH)', '.FB_HIGH(FB_HIGH)',
                 '.TRANSPARENCY(TRANSPARENCY)', '.DOT_ORIGIN(DOT_ORIGIN)'):
        assert sat.count(port) == 1, port
    assert sat.count('.DIRECT_RGB(DIRECT_RGB)') == 2
    old = source('src/fpga/pocket_rtl/pk_settings.sv', True)
    Path('original.sv').write_text(old.replace('module pk_settings ', 'module original_settings ', 1))


def color():
    def struct(text, name):
        end = text.index('} ' + name + ';') + len(name) + 3
        return text[text.rindex('typedef struct packed', 0, end):end]

    def function(text, name):
        start = text.index(name + '(')
        return text[text.rindex('function ', 0, start):text.index('endfunction', start) + 11]

    saturn = RTL / 'rtl/Saturn'
    one = (saturn / 'VDP1/VDP1_pkg.sv').read_text()
    two = (saturn / 'VDP2/VDP2_pkg.sv').read_text()
    logic = (saturn / 'VDP2/VDP2.sv').read_text()
    start = logic.index('DIRECT_RGB <=')
    gate = logic[logic.rindex('always @', 0, start):logic.index('end', start) + 3]
    parts = [struct(one, 'RGB_t')]
    parts += [function(one, n) for n in ('GouraudAdd', 'ColorHalf', 'ColorAdd', 'ColorCalc')]
    parts += [struct(two, 'SPCTL_t'), struct(two, 'SpriteDotData_t'), function(two, 'SpriteData')]
    template = (HERE / 'color.sv.in').read_text()
    Path('color.sv').write_text(template.replace('/*functions*/', '\n'.join(parts)).replace('/*gate*/', gate))


def vdp1(stock):
    macros(stock)
    prefix = 'src/fpga/rtl/Saturn/VDP1/'
    Path('VDP1_pkg.sv').write_text(source(prefix + 'VDP1_pkg.sv', stock))
    text = source(prefix + 'VDP1.sv', stock)

    def replace(pattern, target, count=1):
        nonlocal text
        text, found = re.subn(pattern, target, text)
        if found != count:
            raise ValueError(f'Expected {count} occurrences of {pattern}, found {found}')

    # Quartus accepts these procedural outputs as variables.
    replace(r'\boutput(\s+(?:\[15:\s*0\]\s+)?(?:IRQ_N|VOUTO),)', r'output reg\1', 2)
    # Inject only the initial start pulse. Preserve all native start sources.
    replace(r'\bFRAME_START(\s*<=)', r'frame_native\1', 4)
    replace(r'bit\s+FRAME_START;', 'bit frame_native;\n    wire FRAME_START = frame_native | sim_start;')
    ports = 'input sim_start,\n'
    if stock:
        ports += 'input [1:0] TRANSPARENCY, input DIRECT_RGB,\n'
    probes = {
        'tvm': (3, 'TVMR.TVM'), 'burst': (1, 'FBRAM_SEL && BURST'),
        'cpuwp': (1, 'CPU_FB_WPEND'), 'done': (1, 'DRAW_END'),
        'read': (1, 'FB_READ_PEND'), 'draw': (1, 'FB_DRAW_PEND'),
        'wait': (1, 'FB_DRAW_WAIT'), 'x': (12, 'DRAW_X'), 'y': (12, 'DRAW_Y'),
        'orig': (16, 'ORIG_C'), 'shade': (15, 'DRAW_GHCOLOR'),
        'tp': (1, 'TP'), 'inside': (1, 'SCLIP'), 'pmod': (16, 'CMD.CMDPMOD'),
        'cmd': (6, 'CMD_ST'), 'addr': (18, 'CMD_ADDR'),
    }
    assigns = ''
    for name, (width, expr) in probes.items():
        ports += f'output wire [{width-1}:0] sim_{name},\n'
        assigns += f'assign sim_{name} = {expr};\n'
    # EC is a block local. Tap it in the same combinational block.
    replace(r'module VDP1 \(', 'module VDP1 (\n' + ports + 'output logic sim_ec,')
    replace('FB_DRAW_D = CALC_C;', 'sim_ec = EC;\n        FB_DRAW_D = CALC_C;')
    text = text.replace('endmodule', assigns + 'endmodule', 1)
    Path('VDP1.sv').write_text(text)


def origin():
    macros()
    # The upstream simulation-only reset code still names removed arrays.
    # Use the synthesis view and preserve source line numbers for diagnostics.
    lines = (RTL / 'rtl/Saturn/VDP2/VDP2.sv').read_text().splitlines()
    skip = False
    with Path('VDP2.sv').open('w') as fp:
        for line in lines:
            if 'synopsys translate_off' in line:
                skip = True
            print('' if skip else line, file=fp)
            if 'synopsys translate_on' in line:
                skip = False
    assert not skip


if __name__ == '__main__':
    test = sys.argv[1]
    if test == 'display':
        old = source('src/fpga/glue/av_video.sv', True)
        Path('stock.sv').write_text(old.replace('module av_video ', 'module av_video_stock ', 1))
    elif test in ('stock', 'vdp1'):
        vdp1(test == 'stock')
    elif test == 'fetch':
        top = re.sub(r'\s+', '', (RTL / 'pocket_rtl/saturn_top.sv').read_text())
        assert top.count('.mesh_fetch(&set_transparency),') == 1
        Path('original.sv').write_text(source('src/fpga/glue/vdp1fb_ext.sv', True))
    else:
        {'color': color, 'settings': settings, 'origin': origin}[test]()
