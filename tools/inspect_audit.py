#!/usr/bin/env python3
"""Read an assisted host's JSONL audit log. Structural checks, not signature verification."""
import argparse
import datetime as dt
import json
from pathlib import Path

MAX_LINE = 65536
MAX_FILE = 128 * 1024 * 1024
FIELDS = {'seq', 'utc', 'elapsed_ms', 'session', 'peer', 'event', 'actor', 'detail', 'result'}


def inspect(path, emit=print):
    session = peer = None
    last = -1
    count = 0
    complete = False
    total = 0
    with Path(path).open('rb') as f:
        while line := f.readline(MAX_LINE + 1):
            total += len(line)
            if total > MAX_FILE or len(line) > MAX_LINE:
                raise ValueError('journal size limit exceeded')
            if not line.endswith(b'\n'):
                emit('INCOMPLETE: truncated last line')
                return False
            r = json.loads(line.decode('utf-8'))
            if complete or not isinstance(r, dict) or set(r) != FIELDS:
                raise ValueError('invalid event fields or events after session.end')
            count += 1
            if type(r['seq']) is not int or r['seq'] != count:
                raise ValueError('missing or out-of-order sequence')
            if type(r['elapsed_ms']) is not int or r['elapsed_ms'] < max(0, last):
                raise ValueError('non-monotonic elapsed time')
            last = r['elapsed_ms']
            for k in FIELDS - {'seq', 'elapsed_ms'}:
                if not isinstance(r[k], str):
                    raise ValueError('invalid field type: '+k)
            if not r['utc'].endswith('Z'):
                raise ValueError('UTC timestamp required')
            dt.datetime.fromisoformat(r['utc'][:-1] + '+00:00')
            if count == 1:
                if r['event'] != 'session.open' or not r['session'] or not r['peer']:
                    raise ValueError('missing session header')
                session, peer = r['session'], r['peer']
            if r['session'] != session or r['peer'] != peer:
                raise ValueError('changed session or peer identity')
            if count != 1 and r['event'] == 'session.open':
                raise ValueError('duplicate session header')
            if r['actor'] not in ('local', 'remote') or not r['event'] or not r['result']:
                raise ValueError('invalid event semantics')
            # Escape terminal control characters in an untrusted file.
            emit(f"{r['utc']}  {json.dumps(r['actor'], ensure_ascii=True)}  "
                 f"{json.dumps(r['event'], ensure_ascii=True)}  "
                 f"{json.dumps(r['detail'], ensure_ascii=True)} -> "
                 f"{json.dumps(r['result'], ensure_ascii=True)}")
            complete = r['event'] == 'session.end'
    emit('Closing event present (not cryptographic proof)' if complete else 'INCOMPLETE: no closing event')
    return complete


if __name__ == '__main__':
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('file', type=Path)
    args = ap.parse_args()
    try:
        raise SystemExit(0 if inspect(args.file) else 2)
    except (OSError, ValueError, UnicodeError) as e:
        print('Invalid or unreadable journal:', e)
        raise SystemExit(1)
