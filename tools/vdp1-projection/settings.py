#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Run the original and staged settings logic together on asynchronous clocks."""

from pathlib import Path
import json, re, subprocess, sys

from stage import core, system, options, settings
from connect import profile, here, once


def test(repo, dst, out):
    version = profile(repo / system)
    original = json.loads((repo / core / 'interact.json').read_bytes())
    menu = json.loads((dst / core / 'interact.json').read_bytes())
    item = menu['interact']['variables'].pop()
    assert original == menu and item['id'] == 12 and item['address'] == '0x80000044'
    assert item['defaultval'] == 0 and item['enabled'] and item['persist'] and item['writeonly']
    assert [(v['value'], v['name']) for v in item['options']] == options
    assert len(item['name']) <= 23 and all(len(v) <= 23 for k, v in options)
    file = system / 'pocket_rtl/pk_settings.sv'
    before = (repo / file).read_text()
    after = (dst / file).read_text()
    assert settings(before) == after
    subprocess.run(['sha256sum', '--quiet', '-c', 'inputs.sha256'], cwd=dst, check=True)
    old = once(before, 'module pk_settings (', 'module previous_settings (')
    out.mkdir()
    (out / 'previous.sv').write_text(old)
    (out / 'new.sv').write_text(after)
    pins = re.findall(r'^\s*output\s+(?:wire|reg)\s+(?:\[\s*(\d+):0\]\s*)?(\w+)', before, re.M)
    inputs = re.findall(r'^\s*input\s+wire\s+(?:\[\s*\d+:0\]\s*)?(\w+)', before, re.M)
    count = sum(int(n or 0) + 1 for n, port in pins)
    assert len(inputs) == 10 and len(pins) > 14
    conns = [f'wire [{count - 1}:0] legacy_bits, new_bits;']
    for label, unit in [('legacy', 'previous_settings'), ('new', 'pk_settings')]:
        start = 0
        mapping = ['.' + s + '(' + s + ')' for s in inputs]
        debug = []
        for n, port in pins:
            end = start + int(n or 0)
            pin = f'.{port}({label}_bits[{end}:{start}])'
            if port.startswith('dbg_'):
                debug.append(pin)
            else:
                mapping.append(pin)
            start = end + 1
        if label == 'new':
            mapping.append('.project_rows(project_rows)')
        conns.append(
            f'{unit} {label}_dut('
            + ','.join(mapping)
            + '\n`ifdef A6_DBG\n,'
            + ','.join(debug)
            + '\n`endif\n);'
        )
    tb = once((here / 'settings.sv').read_text(), '// INPUT_AND_OUTPUT_PINS', '\n'.join(conns))
    (out / 'test.sv').write_text(tb)
    print(version, 'comparing up to', count, 'existing bits per clock', flush=True)
    for k in range(8):
        defs = ['-D' + name for i, name in enumerate(['A6_DBG', 'A7_FIX', 'A8_TRIM']) if (1 << i) & k]
        cmd = [
            'iverilog',
            '-g2012',
            '-s',
            'tb_rows',
            *defs,
            '-o',
            'sim',
            'test.sv',
            'new.sv',
            'previous.sv',
        ]
        subprocess.run(cmd, cwd=out, check=True)
        subprocess.run(['vvp', 'sim'], cwd=out, check=True)
    # Check that the bench notices an address alias.
    (out / 'new.sv').write_text(once(after, "6'h11: r_rows", "6'h12: r_rows"))
    subprocess.run(cmd, cwd=out, check=True)
    result = subprocess.run(['vvp', 'sim'], cwd=out, text=True, stdout=subprocess.PIPE)
    assert result.returncode and 'Menu' in result.stdout
    print('PASS eight builds and a deliberately changed menu address')


if __name__ == '__main__':
    assert __debug__
    test(*map(Path, sys.argv[1:]))
