#!/usr/bin/env python3
"""Read-only structural inspection of unencrypted LDREC001 / LDREC002.

Does not decode video, print recorded text, authenticate clear files, or repair
files. Offsets and block ordinals are zero-based, matching the Pascal reader.
"""
import argparse
import collections
import struct
import sys
from pathlib import Path

MAX_SIDE = 32768
MAX_PIXELS = 16777216
MAX_ENCODED = MAX_PIXELS * 8
MAX_BLOCK = MAX_ENCODED + 256
MAX_DELTA = 8 * 1024 * 1024 - 8
KINDS = ('rkEnd', 'rkFrame', 'rkDelta', 'rkCursor', 'rkInput',
         'rkTextReceipt', 'rkLayout', 'rkEpoch', 'rkMarker')


class Invalid(ValueError):
    pass


def require(ok, reason):
    if not ok:
        raise Invalid(reason)


def encoded(p):
    require(35 < len(p) <= 35 + MAX_ENCODED, 'invalid encoded frame length')
    codec, fmt, key, w, h, stride, seq, ms, n = struct.unpack_from('<BBBIIIQQI', p)
    require(codec <= 3 and fmt <= 3 and key <= 1, 'invalid codec, pixel format or key flag')
    require(1 <= w <= MAX_SIDE and 1 <= h <= MAX_SIDE and w * h <= MAX_PIXELS,
            'invalid frame dimensions')
    require(stride == w * (3 if fmt < 2 else 4) and n == len(p) - 35,
            'invalid stride or encoded payload length')
    return codec, key, w, h, seq, ms


def delta(p, previous):
    require(28 <= len(p) <= MAX_DELTA, 'invalid delta length')
    base, seq, ms, count = struct.unpack_from('<QQQI', p)
    require(0 < base < seq and 1 <= count <= 128, 'invalid delta header')
    require(base == previous, f'delta base {base} does not match last frame {previous}')
    pos = 28
    total = 0
    for _ in range(count):
        require(len(p) - pos >= 20, 'truncated patch header')
        x, y, w, h, n = struct.unpack_from('<IIIII', p, pos)
        pos += 20
        require(w > 0 and h > 0 and x + w <= MAX_SIDE and y + h <= MAX_SIDE,
                'invalid patch rectangle')
        total += w * h
        require(total <= MAX_PIXELS and 35 < n <= len(p) - pos, 'invalid patch size')
        codec, key, ew, eh, es, et = encoded(p[pos:pos+n])
        require((w, h, seq, ms) == (ew, eh, es, et) and codec != 3 and key == 1,
                'inconsistent patch metadata')
        pos += n
    require(pos == len(p), 'trailing delta bytes')
    return seq


def cursor(p):
    require(29 <= len(p) <= 29 + 256 * 256 * 4, 'invalid cursor length')
    flags, x, y, w, h, hx, hy, _ = struct.unpack_from('<B7I', p)
    require(flags <= 7 and max(x, y, w, h, hx, hy) <= 65535, 'invalid cursor header')
    if flags & 2:
        require(flags == 7 and 1 <= w <= 256 and 1 <= h <= 256 and hx < w and hy < h
                and len(p) == 29 + w * h * 4, 'invalid visible cursor')
    else:
        require(w == h == hx == hy == 0 and len(p) == 29, 'invalid hidden cursor')


def layout(p):
    require(25 <= len(p) <= 25 + 64 * (33 + 128), 'invalid layout length')
    w, h, x, y, bw, bh, count = struct.unpack_from('<iiiiiiB', p)
    require(1 <= w <= MAX_SIDE and 1 <= h <= MAX_SIDE and w*h <= MAX_PIXELS
            and bw > 0 and bh > 0 and x+bw <= 2147483647 and y+bh <= 2147483647
            and count <= 64, 'invalid desktop bounds')
    pos = 25
    ids = set()
    for _ in range(count):
        require(len(p) - pos >= 33, 'truncated display header')
        ident, ix, iy, iw, ih, pw, ph, n = struct.unpack_from('<QiiiiiiB', p, pos)
        pos += 33
        require(1 <= n <= 128 and pos+n <= len(p), 'invalid display name length')
        require(all(32 <= c != 127 for c in p[pos:pos+n]), 'invalid display name')
        require(ident not in ids, 'duplicate display id')
        ids.add(ident)
        require(1 <= pw <= MAX_SIDE and 1 <= ph <= MAX_SIDE and iw > 0 and ih > 0
                and x <= ix and y <= iy and ix+iw <= x+bw and iy+ih <= y+bh,
                'invalid display bounds')
        require((ix-x+iw)*w//bw > (ix-x)*w//bw and (iy-y+ih)*h//bh > (iy-y)*h//bh,
                'display maps to an empty surface region')
        pos += n
    require(pos == len(p), 'trailing display layout bytes')


def input_event(p):
    require(len(p) == 14, 'invalid input length')
    kind, down, code, _, _, wheel = struct.unpack('<BBIHHi', p)
    require(kind <= 4 and down <= 1 and -20 <= wheel <= 20, 'invalid input header')
    valid = ((kind == 0 and code == down == wheel == 0) or
             (kind == 1 and 1 <= code <= 3 and wheel == 0) or
             (kind == 2 and 1 <= code <= 255 and wheel == 0) or
             (kind == 3 and code == down == 0 and wheel != 0) or
             (kind == 4 and 32 <= code <= 0x10ffff and not 0xd800 <= code <= 0xdfff
              and down == wheel == 0))
    require(valid, 'invalid input event')


def inspect(path):
    counts = collections.Counter()
    previous, sequence, ordinal, keys = 0, 0, 0, 0
    legacy_start = None
    with path.open('rb') as f:
        size = path.stat().st_size
        header = f.read(25)
        require(len(header) == 25, 'truncated recording header')
        require(header[:8] in (b'LDREC001', b'LDREC002'), 'unknown recording signature')
        require(header[8] <= 1, 'invalid protection mode')
        require(header[8] == 0, 'encrypted file: use Pascal reader with its protector')
        version = int(chr(header[7]))
        while True:
            offset = f.tell()
            try:
                prefix = f.read(4)
                require(prefix != b'', 'missing end marker (recording not finalized)')
                require(len(prefix) == 4, 'truncated block length')
                n, = struct.unpack('<I', prefix)
                require(0 < n <= MAX_BLOCK, f'invalid block length {n}')
                require(n <= size - f.tell(), f'truncated block payload: expected {n}, remaining {size-f.tell()}')
                b = f.read(n)
                require(len(b) == n, 'truncated block payload')
                if version == 1:
                    require(b == b'\0' or b[0] == 1, 'invalid legacy record type')
                    kind, p = b[0], memoryview(b)[1:]
                    ms = previous
                else:
                    require(len(b) >= 9, 'truncated event header')
                    kind, ms = struct.unpack_from('<BQ', b)
                    require(kind < len(KINDS), f'unknown record type {kind}')
                    p = memoryview(b)[9:]
                    require(ms >= previous, f'timestamp goes backwards: {ms} < {previous}')
                if kind == 0:
                    require(len(p) == 0, 'invalid end payload')
                    require(f.tell() == size, 'unexpected bytes after end marker')
                elif kind == 1:
                    _, key, _, _, sequence, frame_ms = encoded(p)
                    if version == 2:
                        require(key == 1, 'full frame is not independent')
                    else:
                        if legacy_start is None:
                            legacy_start = frame_ms
                        ms = max(previous, frame_ms - legacy_start)
                    keys += key
                    require(keys <= 1000000, 'too many indexed keyframes')
                elif kind == 2:
                    sequence = delta(p, sequence)
                elif kind == 3:
                    cursor(p)
                elif kind == 4:
                    input_event(p)
                elif kind == 5:
                    require(len(p) == 11, 'invalid receipt length')
                    ident, requested, injected, status = struct.unpack('<QBBB', p)
                    require(ident > 0 and 1 <= requested <= 64 and injected <= requested
                            and status <= 7 and ((status == 0) == (requested == injected)), 'invalid receipt')
                elif kind == 6:
                    layout(p)
                elif kind == 7:
                    require(len(p) == 8 and struct.unpack('<Q', p)[0] != 0, 'invalid epoch')
                    sequence = 0
                elif kind == 8:
                    require(1 <= len(p) <= 4096, 'invalid marker length')
                counts[KINDS[kind]] += 1
                previous = ms
                ordinal += 1
                if kind == 0:
                    return version, ms, ordinal, counts
            except Invalid as exc:
                raise Invalid(f'Block {ordinal} at byte {offset}: {exc}') from None


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('file', type=Path)
    args = parser.parse_args()
    try:
        version, duration, count, counts = inspect(args.file)
    except (OSError, Invalid) as exc:
        print(f'INVALID / NOT CHECKED: {exc}', file=sys.stderr)
        return 1
    print(f'OK: LDREC00{version}, {count} blocks, {duration} ms (structure only)')
    print(', '.join(f'{k}={v}' for k, v in counts.items()))
    return 0


if __name__ == '__main__':
    sys.exit(main())
