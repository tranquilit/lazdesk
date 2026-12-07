#!/usr/bin/env python3
"""Build portable tests/examples with FPC; Lazarus packages/apps with lazbuild."""

import argparse
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

parser = argparse.ArgumentParser()
parser.add_argument(
    'target', choices=['test', 'examples', 'examples-smoke', 'examples-ide', 'jpeg', 'jpeg-fallback', 'crypto', 'ws', 'tunnel', 'relay', 'x11', 'session', 'apps', 'sdk', 'benchmarks']
)
parser.add_argument('--mormot', default=os.getenv('MORMOT2_DIR'))
parser.add_argument('--fpc', default='fpc')
parser.add_argument('--lazbuild', default='lazbuild')
parser.add_argument('--ws-tls', nargs=4, metavar=('HOST', 'CERT', 'KEY', 'CA'),
                    help='also test a verified TLS loopback WebSocket')
args = parser.parse_args()


def run(cmd):
    print('+', ' '.join(map(str, cmd)), flush=True)
    subprocess.run(list(map(str, cmd)), check=True, cwd=ROOT)


def need(tool):
    if not shutil.which(tool):
        sys.exit('NOT RUN: missing executable ' + tool)


def compile_program(path, platform=False, mormot=False, optimized=False):
    need(args.fpc)
    name = path.stem
    output = ROOT / 'build' / name
    output.mkdir(parents=True, exist_ok=True)

    units = sorted({p.parent for p in (ROOT/'src').rglob('lazdesk.*.pas')})
    if platform:
        units += [ROOT/'src/platform'/x for x in ['shared','host','viewer']]
    if mormot:
        if not args.mormot:
            sys.exit('Set MORMOT2_DIR or --mormot')
        src = Path(args.mormot).resolve() / 'src'
        units += [src] + sorted(x for x in src.iterdir() if x.is_dir())

    cmd = [
        args.fpc, '-B', *(['-O2'] if optimized else ['-Cr','-Co','-gl']),
        *['-Fu' + str(x) for x in units],
        *['-Fi' + str(x) for x in units],
        '-FU' + str(output), '-FE' + str(output), str(path),
    ]
    run(cmd)
    return output / (name + ('.exe' if os.name == 'nt' else ''))


if args.target == 'test':
    exe = compile_program(ROOT / 'tests/test_core.lpr')
    with tempfile.TemporaryDirectory(prefix='ldrec-fixture-') as folder:
        fixture = Path(folder) / 'session-demo.ldrec'
        run([sys.executable, ROOT / 'tools/make_recording_fixture.py', fixture])
        run([sys.executable, ROOT / 'tools/inspect_recording.py', fixture])
        run([exe, fixture])
    for name in ['test_sdk', 'test_sdk_config', 'test_sdk_facade', 'test_recording_reuse', 'test_display_sets', 'test_resource_limits']:
        run([compile_program(ROOT/'tests'/f'{name}.lpr')])
elif args.target == 'sdk':
    for name in ['test_sdk', 'test_sdk_config', 'test_sdk_facade', 'test_recording_reuse', 'test_display_sets', 'test_resource_limits']:
        run([compile_program(ROOT/'tests'/f'{name}.lpr')])
elif args.target == 'benchmarks':
    for name in ['bench_resources', 'bench_multipeer']:
        run([compile_program(ROOT / 'benchmarks' / (name + '.lpr'), optimized=True)])
elif args.target == 'jpeg':
    run([compile_program(ROOT / 'tests/test_jpeg.lpr', platform=True)])
elif args.target == 'jpeg-fallback':
    run([compile_program(ROOT / 'tests/test_jpeg_fallback.lpr', platform=True),
         ROOT / 'tests/fixtures/turbo_5x3.jpg'])
elif args.target == 'crypto':
    run([compile_program(ROOT / 'tests/test_mormot_crypto.lpr', mormot=True)])
elif args.target == 'ws':
    run([compile_program(ROOT / 'tests/test_ws.lpr', platform=True, mormot=True),
         *(args.ws_tls or [])])
elif args.target == 'tunnel':
    run([compile_program(ROOT / 'tests/test_tunnel.lpr', mormot=True)])
elif args.target == 'relay':
    compile_program(ROOT / 'applications/relay/LazDeskRelay.lpr', mormot=True)
elif args.target == 'session':
    if not sys.platform.startswith('linux'):
        sys.exit('Logind session regression test requires Linux')
    cc = os.getenv('CC', 'cc')
    need(cc)
    output = ROOT / 'build' / 'test_session_linux'
    output.mkdir(parents=True, exist_ok=True)
    run(['sh', ROOT / 'native/session/build.sh', output])
    exe = output / 'test_session_linux'
    run([cc, '-std=c11', '-O2', '-Wall', '-Wextra', '-Werror',
         ROOT / 'tests/test_session_linux.c', '-ldl', '-o', exe])
    run([exe])
elif args.target == 'x11':
    if not sys.platform.startswith('linux'):
        sys.exit('X11 regression test requires Linux')
    need('xvfb-run')
    exe = compile_program(ROOT / 'tests/test_x11.lpr', platform=True)
    run(['xvfb-run', '-a', 'env', 'XDG_SESSION_TYPE=x11', exe])
elif args.target == 'examples-smoke':
    # Synthetic deterministic console demos, no real desktop or network.
    # Keep generated images and recordings out of the user's project folder.
    for name in ['quick_start', 'tutorial_session', 'processing_demo', 'codec_roundtrip', 'delta_roundtrip',
                 'record_play', 'memory_session', 'recorded_session', 'shared_preview', 'sdk_admissions']:
        exe = compile_program(ROOT / 'examples' / f'{name}.lpr',
                              platform=(name in ('codec_roundtrip', 'tutorial_session')))
        with tempfile.TemporaryDirectory(prefix=name + '-') as folder:
            print('+', exe, '(isolated example output)', flush=True)
            subprocess.run([str(exe)], check=True, cwd=folder, timeout=60)
elif args.target == 'examples':
    # Console projects without mORMot2, including native capture and FCL JPEG.
    for name, platform in [
        ('quick_start', False), ('tutorial_session', True), ('capture_ppm', True), ('display_set', True), ('routed_preview', True), ('processing_demo', False),
        ('codec_roundtrip', True), ('delta_roundtrip', False),
        ('record_play', False), ('memory_session', False), ('recorded_session', False),
        ('shared_preview', False), ('sdk_admissions', False), ('sdk_recording_index', True),
        ('session_capture_cli', True),
    ]:
        compile_program(ROOT / 'examples' / f'{name}.lpr', platform=platform)
    if args.mormot:
        for name in ['encrypted_recording', 'tunnel_credentials', 'synthetic_share', 'remote_snapshot', 'embedded_opendirect']:
            compile_program(ROOT / 'examples' / f'{name}.lpr', platform=True, mormot=True)
else:
    need(args.lazbuild)
    if not args.mormot:
        sys.exit('Set MORMOT2_DIR or --mormot')

    m = Path(args.mormot).resolve() / 'packages/lazarus/mormot2.lpk'
    run([args.lazbuild, '--add-package-link', m])

    for name in [
        'LazDeskCore', 'LazDeskEngine', 'LazDeskSDK', 'LazDeskCompat', 'LazDeskNative', 'LazDeskCodecs',
        'LazDeskNetwork', 'LazDeskLCL', 'LazDeskRuntime', 'LazDeskFull',
    ]:
        f = ROOT / 'packages' / f'{name}.lpk'
        run([args.lazbuild, '--add-package-link', f])

    if args.target == 'examples-ide':
        projects = sorted((ROOT / 'examples').rglob('*.lpi'))
    else:
        projects = [
            ROOT / 'applications/relay/LazDeskRelay.lpi',
            ROOT / 'applications/server/LazDeskServer.lpi',
            ROOT / 'applications/client/LazDeskClient.lpi',
            ROOT / 'examples/local_preview.lpi',
        ]
    for f in projects:
        run([args.lazbuild, f])
