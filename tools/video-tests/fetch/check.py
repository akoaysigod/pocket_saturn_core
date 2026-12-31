#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Exercise the installed controller at its PSRAM pins with read-ahead off and on."""

import argparse
import csv
import os
from pathlib import Path
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent


def cases(path):
    with path.open() as stream:
        rows = list(csv.DictReader(stream))
    by_name = {r['case']: r for r in rows}
    if len(by_name) != 18 or len(rows) != 18:
        raise ValueError(f'Incomplete test in {path}')
    return by_name


def check(off, on):
    if (off / 'metrics.csv').read_bytes() != (HERE / 'stock.csv').read_bytes():
        raise ValueError('Disabling read-ahead changed baseline results')
    if (off / 'defs.f').read_bytes().replace(b'BENCH_MESH_FETCH=0', b'BENCH_MESH_FETCH=1') != (
        on / 'defs.f'
    ).read_bytes():
        raise ValueError('Additional configuration differences')
    before, after = [cases(d / 'metrics.csv') for d in (off, on)]
    for name, row in before.items():
        other = after[name]
        for field in ('draw_reads', 'cpu_reads', 'writes', 'masked', 'erases', 'display_checks'):
            if row[field] != other[field]:
                raise ValueError(f'Workload changed on {name} at {field}')
        # A display fill is 32 words. Only the draw port changes burst length.
        if not 0 < int(other['sys_clocks']) or int(other['read_words']) < int(other['read_commands']):
            raise ValueError(name)
    for name in ('dense_rgb', 'reverse_rgb', 'sparse_rgb', 'cpu_scattered'):
        a, b = [int(data[name]['sys_clocks']) for data in (before, after)]
        limit = a + 10 if name in ('sparse_rgb', 'cpu_scattered') else a * 3 // 4
        if b > limit:
            raise ValueError(f'{name} used {b} clocks, expected at most {limit}')
        print(f'PASS {name} {a} -> {b} system clocks')
    print('PASS 18 pin-level cases and unchanged clocks with read-ahead disabled')


def run(rtl, work, original=None):
    if original is not None:
        env = dict(os.environ, OUT='stock', WORKDIR=str(work), GLUE=str(rtl / 'glue'))
        subprocess.run(['bash', HERE / 'run.sh', rtl, original.resolve(strict=True)], env=env, check=True)
        if (work / 'stock/metrics.csv').read_bytes() != (HERE / 'stock.csv').read_bytes():
            raise ValueError('Original RTL differs from the baseline measurements')
    for mode in ('0', '1'):
        log = work / f'pin{mode}.log'
        env = dict(os.environ, OUT='run' + mode, WORKDIR=str(work), GLUE=str(rtl / 'glue'))
        with log.open('w') as out:
            result = subprocess.run(
                ['bash', HERE / 'run.sh', rtl, rtl / 'glue/vdp1fb_ext.sv', f'BENCH_MESH_FETCH={mode}'],
                env=env,
                stdout=out,
                stderr=subprocess.STDOUT,
            )
        if result.returncode:
            print(log.read_text()[-4000:])
            result.check_returncode()
        print((work / ('run' + mode) / 'run.log').read_text(), end='')
    check(work / 'run0', work / 'run1')


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('fpga', type=Path, help='src/fpga containing ap_core.qsf')
    cli.add_argument('--original', type=Path, help='Original glue/vdp1fb_ext.sv for a fresh control run')
    args = cli.parse_args()
    with tempfile.TemporaryDirectory(prefix='psram-') as out:
        run(args.fpga.resolve(strict=True), Path(out), args.original)
