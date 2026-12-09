import json
import sys
import tempfile
import unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from inspect_audit import inspect


def event(seq, name, **kwargs):
    e = dict(seq=seq, utc='2026-12-07T12:00:00.000Z', elapsed_ms=seq,
             session='s', peer='helper', event=name, actor='local', detail='', result='ok')
    e.update(kwargs)
    return e


class Journal(unittest.TestCase):
    def run_log(self, events, tail=b''):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/'session.jsonl'
            p.write_bytes(b''.join(json.dumps(x).encode()+b'\n' for x in events)+tail)
            return inspect(p,lambda _: None)

    def test_complete(self):
        self.assertTrue(self.run_log([event(1,'session.open'),event(2,'session.end')]))
    def test_incomplete(self):
        self.assertFalse(self.run_log([event(1,'session.open')]))
    def test_partial_tail(self):
        self.assertFalse(self.run_log([event(1,'session.open')],b'{"seq":'))
    def test_missing_sequence(self):
        with self.assertRaises(ValueError):
            self.run_log([event(1,'session.open'),event(3,'session.end')])
    def test_wrong_identity(self):
        with self.assertRaises(ValueError):
            self.run_log([event(1,'session.open'),event(2,'session.end',peer='other')])
    def test_after_end(self):
        with self.assertRaises(ValueError):
            self.run_log([event(1,'session.open'),event(2,'session.end'),event(3,'control.request')])
    def test_elapsed(self):
        with self.assertRaises(ValueError):
            self.run_log([event(1,'session.open'),event(2,'session.end',elapsed_ms=0)])
    def test_bad_utc(self):
        with self.assertRaises(ValueError):
            self.run_log([event(1,'session.open',utc='local time')])
    def test_empty(self):
        self.assertFalse(self.run_log([]))
    def test_oversize_line(self):
        with self.assertRaises(ValueError):
            self.run_log([event(1,'session.open',detail='x'*70000)])
