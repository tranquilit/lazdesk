#!/usr/bin/env python3
"""Generate the Lazarus runtime packages and reference projects."""

from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
CORE = [
    'core', 'desktop', 'desktop.worker', 'cursor', 'capture', 'capture.worker', 'input', 'input.shared', 'clipboard',
    'processing', 'surface.pool', 'compositor', 'presentation', 'codec', 'delta', 'tiles', 'flow', 'pipeline',
    'worker', 'video.worker', 'video.fragments', 'renderer.ppm', 'transport', 'transport.memory', 'serialization',
    'protocol', 'security', 'recording', 'recording.capture', 'recording.timeline', 'recording.session', 'metrics', 'session', 'clipboard.sync',
]
PACKAGES = {
    'LazDeskCore': (CORE, [], []),
    'LazDeskCompat': (
        ['@kvm_frame', '@kvm_surface', '@kvm_wire', '@kvm_extwire'],
        ['LazDeskCore'], ['shared'],
    ),
    'LazDeskNative': (
        ['platform.native'], ['LazDeskCore', 'LazDeskCompat'], ['shared', 'server'],
    ),
    'LazDeskCodecs': (
        ['codec.jpeg', 'codec.h264'], ['LazDeskCore', 'LazDeskCompat'],
        ['shared', 'server', 'client'],
    ),
    'LazDeskNetwork': (
        ['security.mormot', 'transport.websocket', 'transport.direct',
         'tunnel.websocket', 'tunnel.relay'],
        ['LazDeskCore', 'mormot2'], ['shared', 'server'],
    ),
    'LazDeskLCL': (['renderer.lcl', 'renderer.windows'], ['LazDeskCore', 'LCL'], []),
    'LazDeskRuntime': (
        ['runtime'],
        ['LazDeskCore', 'LazDeskNative', 'LazDeskCodecs', 'LazDeskNetwork'], [],
    ),
    'LazDeskFull': (['full'], ['LazDeskRuntime', 'LazDeskLCL'], []),
}
PROJECTS = [
    ('applications/relay', 'LazDeskNextRelay', ['LazDeskNetwork']),
    ('applications/server', 'LazDeskNextServer', ['LazDeskRuntime']),
    ('applications/client', 'LazDeskNextClient',
     ['LazDeskCore', 'LazDeskCodecs', 'LazDeskNetwork', 'LazDeskLCL']),
    ('examples', 'quick_start', ['LazDeskCore']),
    ('examples', 'recorded_session', ['LazDeskCore']),
    ('examples', 'tutorial_session', ['LazDeskCore', 'LazDeskCodecs']),
    ('examples', 'capture_ppm', ['LazDeskCore', 'LazDeskNative']),
    ('examples', 'processing_demo', ['LazDeskCore']),
    ('examples', 'codec_roundtrip', ['LazDeskCore', 'LazDeskCodecs']),
    ('examples', 'delta_roundtrip', ['LazDeskCore']),
    ('examples', 'record_play', ['LazDeskCore']),
    ('examples', 'local_preview', ['LazDeskCore', 'LazDeskNative', 'LazDeskLCL', 'LCL']),
    ('examples', 'preview_record', ['LazDeskCore', 'LazDeskCodecs', 'LazDeskLCL', 'LCL']),
    ('examples', 'session_capture_cli', ['LazDeskCore', 'LazDeskNative', 'LazDeskCodecs']),
    ('examples', 'session_capture', ['LazDeskCore', 'LazDeskNative', 'LazDeskCodecs', 'LazDeskLCL', 'LCL']),
    ('examples', 'recording_viewer', ['LazDeskCore', 'LazDeskCodecs', 'LazDeskLCL', 'LCL']),
    ('examples', 'multiview', ['LazDeskCore', 'LazDeskLCL', 'LCL']),
    ('examples', 'memory_session', ['LazDeskCore']),
    ('examples', 'encrypted_recording', ['LazDeskCore', 'LazDeskNetwork']),
    ('examples', 'synthetic_share', ['LazDeskCore', 'LazDeskCodecs', 'LazDeskNetwork', 'mormot2']),
    ('examples', 'remote_snapshot', ['LazDeskCore', 'LazDeskCodecs', 'LazDeskNetwork', 'mormot2']),
]


def node(parent, tag, value=None, **attrs):
    if value is not None:
        attrs['Value'] = str(value)
    return ET.SubElement(parent, tag, attrs)


def save(tree, path):
    ET.indent(tree, space='  ')
    ET.ElementTree(tree).write(path, encoding='utf-8', xml_declaration=True)


for name, (units, deps, vendor) in PACKAGES.items():
    x = ET.Element('CONFIG')
    p = node(x, 'Package', Version='5')
    node(p, 'Name', name)
    node(p, 'Type', 'RunTimeOnly')
    node(p, 'AutoUpdate', 'AsNeeded')
    node(p, 'Description', 'LazDesk Next runtime package')
    node(p, 'Version', Major='0', Minor='4', Release='1')

    opts = node(p, 'CompilerOptions')
    node(opts, 'Version', 11)
    paths = node(opts, 'SearchPaths')
    node(paths, 'OtherUnitFiles', ';'.join(
        ['../src'] + [f'../vendor/lazdesk/{v}' for v in vendor]
    ))
    node(paths, 'UnitOutputDirectory', f'lib/{name}/$(TargetCPU)-$(TargetOS)')

    files = node(p, 'Files')
    for u in units:
        i = node(files, 'Item')
        name_u = u[1:] if u.startswith('@') else f'lazdesk.{u}'
        directory = '../vendor/lazdesk/shared' if u.startswith('@') else '../src'
        node(i, 'Filename', f'{directory}/{name_u}.pas')
        node(i, 'UnitName', name_u)

    req = node(p, 'RequiredPkgs')
    for dep in deps:
        node(node(req, 'Item'), 'PackageName', dep)

    use = node(p, 'UsageOptions')
    node(use, 'UnitPath', '$(PkgOutDir)')
    node(use, 'IncludePath', '$(PkgIncPath)')
    save(x, ROOT / 'packages' / f'{name}.lpk')

for rel, name, pkgs in PROJECTS:
    x = ET.Element('CONFIG')
    p = node(x, 'ProjectOptions')
    node(p, 'Version', 12)
    g = node(p, 'General')
    node(g, 'Title', name)
    node(g, 'UseAppBundle', 'False')
    node(g, 'SessionStorage', 'InProjectDir')
    flags = node(g, 'Flags')
    node(flags, 'MainUnitHasCreateFormStatements', 'False')
    modes = node(p, 'BuildModes')
    node(modes, 'Item', Name='Default', Default='True')

    req = node(p, 'RequiredPackages')
    for dep in pkgs:
        node(node(req, 'Item'), 'PackageName', dep)

    i = node(node(p, 'Units'), 'Unit')
    node(i, 'Filename', name + '.lpr')
    node(i, 'IsPartOfProject', 'True')

    opts = node(x, 'CompilerOptions')
    node(opts, 'Version', 11)
    node(node(opts, 'Target'), 'Filename', name)
    # Examples share a directory but must not share compiled project units.
    output = (f'lib/{name}/$(TargetCPU)-$(TargetOS)' if rel == 'examples'
              else 'lib/$(TargetCPU)-$(TargetOS)')
    node(node(opts, 'SearchPaths'), 'UnitOutputDirectory', output)
    save(x, ROOT / rel / (name + '.lpi'))
