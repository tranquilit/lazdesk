"""Structural regression against product-specific runtime environment configuration."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class TestRuntimeConfiguration(unittest.TestCase):
    def test_only_os_desktop_environment_reads_remain(self):
        allowed = {'DISPLAY', 'WAYLAND_DISPLAY', 'XDG_SESSION_TYPE', 'XDG_SESSION_ID'}
        calls = re.compile(r'\b(?:GetEnvironmentVariable(?:A|W)?|getenv)\s*\(\s*', re.I)
        for folder in ('src', 'native', 'applications', 'examples', 'extensions'):
            for path in (ROOT / folder).rglob('*'):
                if path.suffix not in {'.pas', '.lpr', '.inc', '.c', '.cpp', '.m', '.h'}:
                    continue
                source = path.read_text(encoding='utf-8-sig')
                for call in calls.finditer(source):
                    value = re.match(r"['\"]([^'\"]+)['\"]", source[call.end():])
                    with self.subTest(path=path, offset=call.start()):
                        self.assertIsNotNone(value, 'Nonliteral environment lookup')
                        self.assertIn(value.group(1), allowed)

    def test_no_environment_certificate_loader(self):
        for path in (ROOT / 'src').rglob('*.pas'):
            self.assertNotIn('LoadTunnelCertificatesFromEnvironment', path.read_text(encoding='utf-8-sig'))


if __name__ == '__main__':
    unittest.main()
