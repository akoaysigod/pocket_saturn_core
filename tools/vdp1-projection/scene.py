# SPDX-License-Identifier: GPL-3.0-only
"""Original VDP1 commands. The real texture identifies its source coordinates."""

import struct
from pathlib import Path

base = ((115, 37), (185, 37), (255, 181), (45, 181))


def reverse(v):
    a, b, c, d = v
    return d, c, b, a


def mirror(v):
    return tuple((319 - x, y) for x, y in v)


def rotate(v):
    return tuple((x + 30, y - 26) for x, y in ((y, x) for x, y in v))


def main():
    return [
        ('far', base),
        ('restart', base, 2, 0xA8),
        ('zeros', base),
        ('indexed4', base, 2, 0xC0),
        ('lookup', base, 2, 0xC8),
        ('indexed6', base, 2, 0xD0),
        ('indexed7', base, 2, 0xD8),
        ('indexed8', base, 2, 0xE0),
        ('near', reverse(base)),
        ('mirror', mirror(base)),
        ('turn', rotate(((70, 49), (111, 49), (177, 144), (38, 144)))),
        ('flip_u', base, 0x12),
        ('flip_v', base, 0x22),
        ('flip_uv', reverse(base), 0x32),
        ('alias', base, 3),
        ('alpha', base, 2, 0xA8),
        ('keyed', base, 2, 0xA8),
        ('gouraud', base, 2, 0xEC),
        ('rise', ((40, 30), (140, 10), (150, 20), (80, 70))),
        ('long', ((60, 4), (92, 4), (101, 12), (52, 12)), 2, 0xE8, 64, 255),
        ('corner8', ((126, 0), (134, 0), (146, 198), (114, 198)), 2, 0xE8, 64, 128),
        ('ratio5', ((120, 12), (160, 12), (165, 188), (115, 188))),
        ('frame511', ((58, -227), (112, -227), (190, 284), (14, 284))),
        ('frame512', ((58, -227), (112, -227), (190, 285), (14, 285))),
        ('thin', ((95, 60), (159, 60), (171, 68), (83, 68)), 2, 0xE8, 64, 215),
        ('width', ((70, 85), (134, 85), (152, 109), (48, 109)), 2, 0xE8, 96, 24),
        ('negative_y', ((85, -63), (146, -63), (201, 94), (30, 94))),
        ('bottom', ((85, 188), (146, 188), (201, 300), (30, 300))),
        ('user', base, 2, 0x4E8),
        ('outside', base, 2, 0x6E8),
        ('wrap', ((-18, 30), (45, 30), (73, 157), (-93, 157))),
        ('slant', ((114, 40), (175, 43), (248, 162), (46, 141))),
        ('pitch', ((94, 45), (164, 53), (223, 156), (48, 159))),
        ('spread', ((109, 40), (168, 72), (212, 124), (51, 176))),
        ('square', ((70, 22), (140, 22), (140, 100), (70, 100))),
        ('narrow', ((70, 22), (77, 22), (80, 100), (65, 100))),
        ('severe', ((70, 22), (80, 22), (120, 100), (45, 100))),
        ('flat', ((140, 20), (140, 20), (218, 104), (90, 104))),
        ('folded', ((70, 22), (140, 22), (85, 84), (188, 84))),
        ('notall', ((70, 50), (110, 50), (113, 57), (68, 57))),
        ('short', base, 2, 0xE8, 64, 7),
        ('endcode', base, 2, 0x68),
        ('mesh', base, 2, 0x1E8),
        ('shade', base, 2, 0xEA),
        ('normal', ((50, 24), (0, 0), (0, 0), (0, 0)), 0),
        ('scaled', ((90, 45), (0, 0), (136, 149), (0, 0)), 1),
    ]


def keep(x, y):
    return (x // 7 + y // 3) % 4 != 1


def palette(cm, x, y):
    pixel = (13 * x + 17 * y + 5) & 255
    if cm <= 1:
        return pixel & 15
    return pixel & ((1 << (cm + 4)) - 1)


def encode(points, control=2, mode=0xE8, width=64, height=53, keyed=False):
    assert width % 8 == 0 and 0 < height < 256
    data = [
        [9, 0, 0, 0, 0, 0, 0, 0, 0, 0, 319, 223],
        [10],
        [control, 0, mode, 0, 512, (width << 5) | height, *[z & 0xFFFF for pt in points for z in pt]],
        [0x8000],
    ]
    cm = (mode >> 3) & 7
    if cm == 1:
        data[2][3] = 48
    payload = bytearray()
    if mode & 4:
        data[2].append(16)
    if mode & 0x400:
        data.insert(2, [8, 0, 0, 0, 0, 0, 97, 52, 0, 0, 161, 127])
    for cmd in data:
        payload += struct.pack('>16H', *(cmd + [0] * (16 - len(cmd))))
    if mode & 4:
        assert len(payload) == 128
        payload += struct.pack('>4H', *([0x4210] * 4))
    if cm == 1:
        payload = payload.ljust(384, b'\0') + struct.pack('>16H', *(0x8100 + x for x in range(16)))
    texture = bytearray()
    for y in range(height):
        for x in range(width):
            if cm <= 1:
                if x % 2 == 0:
                    texture.append((palette(cm, x, y) << 4) | palette(cm, x + 1, y))
                continue
            if cm <= 4:
                texture.append(palette(cm, x, y))
                continue
            texel = (0x8000 | (y << 7) | x) if not keyed or keep(x, y) else 0
            texture += struct.pack('>H', texel)
    return payload.ljust(4096, b'\0') + texture


def suite(experiment):
    for args in main():
        for k in [0, 1, 2, 3] if experiment else [0]:
            if args[0] == 'restart' and k in (1, 2):
                continue
            name = f'{args[0]}-{k}'
            yield name, args, k


def write(experiment):
    result = []
    for name, args, k in suite(experiment):
        b = encode(*args[1:], keyed=args[0] in ('keyed', 'zeros'))
        assert len(b) <= 147456
        Path(name + '.bin').write_bytes(b.ljust(147456, b'\0'))
        compete = 'true' if args[0] in ('far', 'near', 'turn', 'alias', 'flip_v', 'wrap') else 'false'
        result.append(f'    trial("{name}",{k},{compete});')
    return '\n'.join(result)
