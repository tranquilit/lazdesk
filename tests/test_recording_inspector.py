#!/usr/bin/env python3
"""Independent Python tests of the read-only LDREC inspector."""
import struct
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
from inspect_recording import inspect, Invalid
from make_recording_fixture import make, encoded


class RecordingInspectorTest(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.path = Path(self.folder.name) / 'test.ldrec'
        self.data = make()

    def check_bytes(self, data):
        self.path.write_bytes(data)
        return inspect(self.path)

    def test_complete(self):
        version, ms, count, kinds = self.check_bytes(self.data)
        self.assertEqual((version, ms, count), (2, 3000, 16))
        self.assertEqual(kinds['rkDelta'], 1)

    def test_legacy(self):
        def block(data):
            return struct.pack('<I', len(data)) + data
        frames = [block(b'\1' + encoded(1, 1, i, ms, b'\x11\x22\x33'))
                  for i, ms in [(1, 1000), (2, 1250)]]
        self.assertEqual(self.check_bytes(b'LDREC001' + bytes(17) + b''.join(frames) +
                                         block(b'\0'))[:3], (1, 250, 3))

    def test_missing_end(self):
        with self.assertRaisesRegex(Invalid, 'Block 15 at byte 353205: missing end marker'):
            self.check_bytes(self.data[:-13])

    def test_truncated(self):
        with self.assertRaisesRegex(Invalid, 'Block 15 at byte 353205: truncated block payload'):
            self.check_bytes(self.data[:-1])

    def test_wrong_kind(self):
        data = bytearray(self.data)
        data[29] = 255
        with self.assertRaisesRegex(Invalid, 'Block 0 at byte 25: unknown record type 255'):
            self.check_bytes(data)

    def test_trailing(self):
        with self.assertRaisesRegex(Invalid, 'unexpected bytes after end marker'):
            self.check_bytes(self.data + b'\x00')

    def test_backward_time(self):
        data = bytearray(self.data)
        struct.pack_into('<Q', data, 179340 + 5, 5)
        with self.assertRaisesRegex(Invalid, 'Block 6.*timestamp goes backwards'):
            self.check_bytes(data)

    def test_wrong_base(self):
        data = bytearray(self.data)
        # Delta has seq 2; change both base and seq so the header is valid,
        # but the base does not match the previous full image.
        struct.pack_into('<QQ', data, 174636 + 13, 9, 10)
        with self.assertRaisesRegex(Invalid, 'Block 5.*delta base 9'):
            self.check_bytes(data)

    def test_wrong_layout(self):
        data = bytearray(self.data)
        data[46 + 13 + 25 + 32] = 0
        with self.assertRaisesRegex(Invalid, 'Block 1.*invalid display name length'):
            self.check_bytes(data)

    def test_protected(self):
        data = bytearray(self.data)
        data[8] = 1
        with self.assertRaisesRegex(Invalid, 'encrypted file'):
            self.check_bytes(data)


if __name__ == '__main__':
    unittest.main()
