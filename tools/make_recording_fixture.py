#!/usr/bin/env python3
"""Independent, deterministic LDREC002 sample; no Pascal or third-party modules."""
import argparse
import struct
from pathlib import Path


def encoded(w, h, sequence, ms, pixels):
    assert len(pixels) == w * h * 3
    return struct.pack('<BBBIIIQQI', 0, 0, 1, w, h, w * 3,
                       sequence, ms, len(pixels)) + pixels


def block(kind, ms, payload=b''):
    body = struct.pack('<BQ', kind, ms) + payload
    return struct.pack('<I', len(body)) + body


def cursor(x, y):
    pixels = bytearray(12 * 16 * 4)
    for row in range(16):
        for col in range(min(12, row // 2 + 1)):
            i = (row * 12 + col) * 4
            pixels[i:i + 4] = bytes([255 if 0 < col < row // 2 else 0] * 3 + [255])
    return struct.pack('<B7I', 7, x, y, 12, 16, 0, 0, 1) + pixels


def make():
    w, h = 320, 180
    base = bytearray()
    for y in range(h):
        for x in range(w):
            # Two distinct virtual displays with simulated windows.
            if y < 14 or y >= h - 12:
                color = (38, 51, 65)
            elif x % 160 in range(15, 145) and y in range(30, 147):
                color = (220, 228, 237) if (y % 16 > 2) else (140, 160, 181)
            else:
                color = (64, 101, 140) if x < 160 else (48, 130, 113)
            base.extend(color)
    layout = struct.pack('<IIiiiiB', w, h, -160, 0, 320, 180, 2)
    for ident, origin, name in [(1, -160, b'Display 1'), (2, 0, b'Display 2')]:
        layout += struct.pack('<QiiiiIIB', ident, origin, 0, 160, 180, 160, 180, len(name)) + name
    # One independent patch (red rectangle) over the first keyframe.
    patch_w, patch_h, x, y = 48, 32, 215, 72
    patch = bytes((218, 90, 67)) * patch_w * patch_h
    payload = encoded(patch_w, patch_h, 2, 700, patch)
    delta = struct.pack('<QQQI', 1, 2, 700, 1) + struct.pack('<IIIII', x, y, patch_w, patch_h, len(payload)) + payload
    final = bytearray(base)
    for row in range(patch_h):
        offset = ((y + row) * w + x) * 3
        final[offset:offset + patch_w * 3] = patch[row * patch_w * 3:(row + 1) * patch_w * 3]
    blocks = [block(7, 0, struct.pack('<Q', 1)), block(6, 0, layout),
              block(1, 0, encoded(w, h, 1, 0, base)), block(3, 0, cursor(5000, 5000)),
              block(3, 350, cursor(50000, 30000)), block(2, 700, delta),
              block(4, 800, struct.pack('<BBI H H i', 1, 1, 1, 50000, 30000, 0)),
              block(4, 850, struct.pack('<BBI H H i', 1, 0, 1, 50000, 30000, 0)),
              block(4, 1000, struct.pack('<BBI H H i', 2, 1, 65, 0, 0, 0)),
              block(4, 1050, struct.pack('<BBI H H i', 2, 0, 65, 0, 0, 0)),
              block(4, 1100, struct.pack('<BBI H H i', 4, 0, 64, 0, 0, 0)),
              block(5, 1200, struct.pack('<QBBB', 1, 1, 1, 0)),
              block(8, 1300, b'Synthetic input only - no injection'),
              block(1, 1600, encoded(w, h, 3, 1600, final)),
              block(3, 2200, cursor(20000, 55000)), block(0, 3000)]
    data = b'LDREC002' + bytes(17) + b''.join(blocks)
    # Check envelope lengths, timestamps and explicit footer independently.
    offset, previous, count = 25, 0, 0
    while offset < len(data):
        n, kind, ms = struct.unpack_from('<IBQ', data, offset)
        assert n >= 9 and offset + 4 + n <= len(data) and ms >= previous
        previous = ms
        offset += 4 + n
        count += 1
    assert offset == len(data) and kind == 0 and n == 9 and previous == 3000 and count == len(blocks)
    return data


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    data = make()
    with args.output.open('xb') as f:
        f.write(data)
    print(f'{args.output}: {len(data)} bytes, 3 s, 16 blocks')
