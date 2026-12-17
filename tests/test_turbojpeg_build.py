"""Builder regressions without needing an installed TurboJPEG or FPC."""
import importlib.util
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT/'tools'/f'{name}.py')
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod

build = load('build_turbojpeg')
audit = load('audit_turbojpeg')

class BuilderTests(unittest.TestCase):
    def test_cpu_and_os_guards(self):
        text = build.feature_include('i386', 'win32', [])
        self.assertIn('{$IFNDEF CPU386}', text)
        self.assertIn('{$IFNDEF WIN32}', text)
        opts = build.pascal_options(Path('stage'), 'i386', 'win32', ['-Xe'])
        self.assertIn('-dLAZDESK_TURBOJPEG_STATIC', opts)
        self.assertNotIn('-dKVM_STANDALONE', opts)
        self.assertIn('-Flstage', opts)

    def test_reject_import_archive(self):
        with tempfile.TemporaryDirectory() as d:
            path = Path(d)/'libturbojpeg.a'
            path.write_bytes(b'!<arch>\n')
            for name in ('__imp_tjCompress2', '__imp__tjCompress2'):
                with patch.object(build, 'symbols', return_value='0000 T tjCompress2\n0000 I '+name+'\n'):
                    with self.assertRaises(build.BuildError):
                        build.assert_archive(path, 'nm', ['tjCompress2'])

    def test_reject_simd_dispatch_only(self):
        with patch.object(build, 'symbols', return_value='0000 T jsimd_can_rgb_ycc\n'):
            with self.assertRaises(build.BuildError):
                build.check_simd(Path('dummy.a'), 'nm', 'x86_64')
        with patch.object(build, 'symbols', return_value='0000 T jsimd_rgb_ycc_convert_sse2\n'):
            build.check_simd(Path('dummy.a'), 'nm', 'x86_64')
            with self.assertRaises(build.BuildError):
                build.check_simd(Path('dummy.a'), 'nm', 'aarch64')

    def test_audit_scope(self):
        self.assertEqual(audit.violations('PE', ['kernel32.dll', 'liblazdesk_dxgi.dll', 'libcrypto.dll']), [])
        self.assertEqual(len(audit.violations('PE', ['turbojpeg.dll','libgcc_s_seh-1.dll','libwinpthread-1.dll'])), 3)
        self.assertEqual(audit.violations('ELF',['libturbojpeg.so.0']), ['libturbojpeg.so.0'])

    @unittest.skipUnless(shutil.which('ar') and shutil.which('cc'), 'C and ar required')
    def test_crt_merge_real_ar_and_reject_startup(self):
        with tempfile.TemporaryDirectory() as d:
            root = Path(d)
            # On systems whose ar does not implement MRI this is a Windows
            # toolchain test, not a requirement on the host's default archiver.
            if 'GNU' not in subprocess.run(['ar','--version'],capture_output=True,text=True).stdout:
                self.skipTest('GNU ar MRI required')
            src = root/'a.c'
            src.write_text('int test_crt(void) { return 1; }')
            obj = root/'a.o'
            subprocess.run(['cc','-c',str(src),'-o',str(obj)],check=True)
            a = root/'libkvm_gcc.a'
            subprocess.run(['ar','rcs',str(a),str(obj)],check=True)
            b = root/'libkvm_wincrt.a'
            build.merge_crt_archives('ar', b, [a])
            self.assertEqual(b.read_bytes()[:8], b'!<arch>\n')
            startup = root/'libmingw32.a'
            shutil.copyfile(a, startup)
            with self.assertRaises(build.BuildError):
                build.merge_crt_archives('ar', b, [startup])

if __name__ == '__main__':
    unittest.main()
