#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Score the connected draw, including every accepted row, write and final PSRAM sample."""

import csv, hashlib, io, sys, subprocess
from pathlib import Path
import scene


def delta(a, b):
    return (b[0] - a[0], b[1] - a[1])


def span(p):
    return max(map(abs, p))


def cross(x, y):
    return x[0] * y[1] - x[1] * y[0]


def dot(x, y):
    return x[0] * y[0] + x[1] * y[1]


def eligible(mode, points, command=2, attr=0xE8, width=64, height=53):
    a, b, c, d = points
    if not mode or command & 15 not in (2, 3) or not attr & 128 or attr & 0x8103 or height < 8:
        return False
    if mode == 3 and not attr & 64:
        return False
    if ((attr >> 3) & 7) > 5 or not width or any(abs(k) > 1023 for p in points for k in p):
        return False
    u, v, l, r = delta(a, b), delta(d, c), delta(a, d), delta(b, c)
    if mode == 1 and (u[1] or v[1] or abs(l[1]) != max(span(l), span(r))):
        return False
    if not 8 <= max(span(l), span(r)) <= 511:
        return False
    lo, hi = sorted((span(u), span(v)))
    if not (8 <= lo <= hi <= 511):
        return False
    first, last = setup(points)[:2]
    if not (5 * min(first, last) <= 4 * max(first, last) and max(first, last) <= 4 * min(first, last)):
        return False
    turn = [cross(x, y) for x, y in ((u, l), (u, r), (v, r), (v, l))]
    return min(turn) > 0 or max(turn) < 0


def setup(points, command=2, attr=0xE8, width=64, height=53):
    a, b, c, d = points
    u = delta(a, b)
    v = delta(d, c)
    both = (c[0] + d[0] - a[0] - b[0], c[1] + d[1] - a[1] - b[1])
    first, last = abs(cross(u, both)), abs(cross(v, both))
    n = max(span(delta(a, d)), span(delta(b, c)))
    return first, last, n, command & 32, width // 8, height


def projected(i, f, g, n, rev, stride, h):
    # Direct rational evaluation. Round in the A-B to D-C direction.
    den = (n - i) * f + i * g
    r = (2 * i * g * (h - 1) + den) // (2 * den)
    return r, (h - 1 - r if rev else r) * stride


def read(base, exp):
    subprocess.run(['sha256sum', '--quiet', '-c', 'inputs.sha256'], cwd=base, check=True)
    results = list(csv.DictReader((base / 'runs.csv').open()))
    assert [z['scene'] for z in results] == [x[0] for x in scene.suite(exp)]
    source = (base / 'VDP1.sv').read_text()
    assert ('row_walk p_walk(' in source) == exp
    samples = {}
    for dat in results:
        name = dat['scene']
        log = (base / (name + '.txt')).read_text().splitlines()
        frame = (base / (name + '.fb')).read_bytes()
        assert len(frame) == 512 * 256 * 2
        assert log[-1].startswith('END ')
        rows = []
        owners = []
        samples[name] = rows, [], dat, int(log[-1].split()[2]), owners
        req = samples[name][1]
        cut = None
        for line in log[:-1]:
            kind, *args = line.split()
            vals = tuple(map(int, args))
            if kind == 'PIX':
                addr, value, owner = vals
                req.append((addr, value))
                owners.append(owner)
            elif kind == 'CUT':
                assert name.startswith('restart-') and cut is None and len(rows) == 1
                assert rows[0] == (int(name.endswith('-3')), 0, 0) and len(req) == vals[0]
                assert 8 <= len(req) < 70 and 64 < vals[1] < 4096 and set(owners) == {1}
                cut = len(req)
                rows.clear()
            else:
                assert kind == 'ROW'
                rows.append(vals)
        assert int(log[-1].split()[1]) == int(dat['cycles']) > 0
        assert len(req) == int(dat['writes']) > 0 and dat['flags'] == '0'
        assert (cut is not None) == name.startswith('restart-')
        assert 1 <= min(owners) <= max(owners) <= len(rows), name
        last = dict(req)
        assert all(int.from_bytes(frame[2 * a : 2 * a + 2], 'big') == p for a, p in last.items()), name
    return samples


def evaluate(orig, now):
    # The off run also checks that dormant arithmetic does not change any timing.
    result = []
    control = read(orig, False)
    samples = read(now, True)
    for name, args, k in scene.suite(True):
        key = args[0]
        vals = args[1:]
        project = eligible(k, *vals)
        shape = setup(*vals)
        rows, req, info, extra, owners = samples[name]
        old, pixels, reference, _, old_owners = control[key + '-0']
        assert len(rows) == len(old) > 0, (name, len(rows), len(old))
        assert {r[0] for r in rows} == {int(project)}, (name, project, rows[0], rows[-1])
        assert not any(r[0] for r in old)
        if key == 'keyed':
            _, ref, _, _, ref_ids = samples['alpha-' + str(k)]
            key_on = [
                (addr, t, i) for (addr, t), i in zip(ref, ref_ids) if scene.keep(t & 127, (t >> 7) & 255)
            ]
            assert [(addr, t, i) for (addr, t), i in zip(req, owners)] == key_on, name
            assert len(req) < len(ref)
        else:
            assert len(req) == len(pixels) and [x for x, _ in req] == [x for x, _ in pixels], name
            assert owners == old_owners, name
        cm = ((vals[2] if len(vals) > 2 else 0xE8) >> 3) & 7
        if key == 'zeros' or cm < 5:
            _, ref, _, _, ref_ids = samples['far-' + str(k)]
            assert ref_ids == owners
            expected = []
            for addr, t in ref:
                u, v = t & 127, (t >> 7) & 255
                if key == 'zeros':
                    value = t if scene.keep(u, v) else 0
                else:
                    value = scene.palette(cm, u, v) + (0x8100 if cm == 1 else 0)
                expected.append((addr, value))
            assert req == expected, (name, next((a, b) for a, b in zip(req, expected) if a != b))
            if key == 'zeros':
                assert any(t == 0 for _, t in req)
        l, r = dict(req), dict(pixels)
        common = l.keys() & r.keys()
        changed = sum(l[x] != r[x] for x in common)
        added, removed = len(l) - len(common), len(r) - len(common)
        # Match event positions only when neither path has changed which
        # pixels are transparent. Always count final addresses separately.
        changes = sum(a != b for a, b in zip(req, pixels)) if key != 'keyed' else ''
        if not project:
            assert rows == old and req == pixels and owners == old_owners and extra == 0, name
            for field, v in info.items():
                if field != 'scene':
                    assert reference[field] == v, (name, field, v, reference[field])
        else:
            assert len(rows) == shape[2] + 1, (name, len(rows), shape)
            assert changed + added + removed > 0, name
            for i, z in enumerate(rows):
                expected = projected(i, *shape)
                assert z[1:] == expected, (name, i, z, expected)
            (a, b, c, d) = vals[0]
            for (x, t), (_, p), owner in zip(req, pixels if key != 'keyed' else req, owners):
                if cm < 5 or key == 'zeros':
                    continue  # checked against the same line's full RGB pattern above
                assert t & 0x807F == p & 0x807F, (name, x, t, p)
                i = owner - 1
                expected = projected(i, *shape)[1] // shape[4]
                assert ((t >> 7) & 255) == expected, (name, owner, x, t, expected)
                if a[1] == b[1] and d[1] == c[1] and abs(a[1] - d[1]) == shape[2]:
                    assert i == abs(x // 512 - a[1])
        raw = b''.join(a.to_bytes(4, 'little') + b.to_bytes(2, 'little') for a, b in req)
        result.append(
            dict(
                scene=key,
                mode=k,
                selected=int(project),
                rows=len(rows),
                writes=len(req),
                changed_writes=changes,
                shared=len(common),
                changed=changed,
                added=added,
                removed=removed,
                cycles=int(info['cycles']),
                baseline=int(reference['cycles']),
                stall=extra,
                sha256=hashlib.sha256(raw).hexdigest(),
            )
        )
    assert all(any(r['mode'] == k and r['selected'] for r in result) for k in (1, 2, 3))
    assert any(r['scene'] == 'alpha' and r['mode'] == 3 and not r['selected'] for r in result)
    assert any(r['scene'] == 'turn' and r['mode'] == 2 and r['selected'] for r in result)
    return result


if __name__ == '__main__':
    assert __debug__
    data = evaluate(Path(sys.argv[1]), Path(sys.argv[2]))
    out = io.StringIO()
    w = csv.DictWriter(out, fieldnames=list(data[0]), lineterminator='\n')
    w.writeheader()
    w.writerows(data)
    file = Path(sys.argv[3])
    if file.exists():
        assert out.getvalue() == file.read_text()
    else:
        file.write_text(out.getvalue())
    print('PASS', len(data), 'connected comparisons')
    for k in range(4):
        r = [x for x in data if x['mode'] == k]
        print(
            'mode',
            k,
            *(
                f'{f}=' + str(sum(x[f] for x in r))
                for f in ('selected', 'rows', 'writes', 'changed', 'cycles', 'baseline', 'stall')
            ),
        )
