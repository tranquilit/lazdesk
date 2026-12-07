#!/usr/bin/env python3
"""Generate the Lazarus runtime packages and reference projects."""

from pathlib import Path
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
# Unit names are independent of their physical directory. Packages express
# actual dependency layers instead of relying on a flattened source search path.
UNIT_PATHS = {p.stem: p for p in (ROOT / 'src').rglob('*.pas')}
CORE = ['core', 'metrics', 'security', 'desktop', 'capture', 'cursor',
        'input', 'clipboard', 'processing', 'surface', 'surface.pool', 'codec',
        'transport', 'transport.memory', 'transport.buffered', 'serialization', 'protocol']
ENGINE = ['desktop.worker', 'capture.worker', 'capture.feed', 'capture.selection', 'capture.displays',
          'input.shared', 'clipboard.sync', 'compositor', 'presentation', 'delta', 'tiles',
          'flow', 'pipeline', 'worker', 'scheduler', 'video.worker', 'video.fragments',
          'renderer.ppm', 'recording', 'recording.capture', 'recording.timeline',
          'recording.session', 'session.types', 'session.server', 'session.client', 'session']
PACKAGES = {
    'LazDeskCore': (CORE, [], []),
    'LazDeskEngine': (ENGINE, ['LazDeskCore'], []),
    'LazDeskSDK': (['settings', 'sharing', 'viewer'], ['LazDeskEngine'], []),
    'LazDeskCompat': (['@kvm_frame', '@kvm_surface', '@kvm_wire', '@kvm_extwire'],
                       ['LazDeskCore'], ['shared']),
    'LazDeskNative': (['platform.native'], ['LazDeskEngine', 'LazDeskCompat'], ['shared', 'host']),
    'LazDeskCodecs': (['codec.jpeg', 'codec.h264'], ['LazDeskCore', 'LazDeskCompat'],
                      ['shared', 'host', 'viewer']),
    'LazDeskNetwork': (['security.mormot', 'transport.websocket', 'transport.direct',
                        'tunnel.websocket', 'tunnel.relay'],
                       ['LazDeskCore', 'LazDeskCompat', 'mormot2'], ['shared', 'host']),
    'LazDeskLCL': (['renderer.lcl', 'renderer.windows'], ['LazDeskEngine', 'LCL'], []),
    'LazDeskRuntime': (['runtime'], ['LazDeskSDK', 'LazDeskNative', 'LazDeskCodecs', 'LazDeskNetwork'], []),
    'LazDeskFull': (['full'], ['LazDeskRuntime', 'LazDeskLCL'], []),
}
PROJECTS = [
    ('applications/relay', 'LazDeskRelay', ['LazDeskNetwork']),
    ('applications/server', 'LazDeskServer', ['LazDeskRuntime']),
    ('applications/client', 'LazDeskClient',
     ['LazDeskCore', 'LazDeskCodecs', 'LazDeskNetwork', 'LazDeskLCL']),
    ('examples', 'quick_start', ['LazDeskCore']),
    ('examples', 'recorded_session', ['LazDeskCore']),
    ('examples', 'tutorial_session', ['LazDeskCore', 'LazDeskCodecs']),
    ('examples', 'capture_ppm', ['LazDeskCore', 'LazDeskNative']),
    ('examples', 'display_set', ['LazDeskCore', 'LazDeskEngine', 'LazDeskNative']),
    ('examples', 'routed_preview', ['LazDeskCore', 'LazDeskEngine', 'LazDeskNative', 'LazDeskSDK']),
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
    ('examples', 'shared_preview', ['LazDeskCore']),
    ('examples', 'encrypted_recording', ['LazDeskCore', 'LazDeskNetwork']),
    ('examples', 'tunnel_credentials', ['mormot2']),
    ('examples', 'synthetic_share', ['LazDeskCore', 'LazDeskCodecs', 'LazDeskNetwork', 'mormot2']),
    ('examples', 'remote_snapshot', ['LazDeskCore', 'LazDeskCodecs', 'LazDeskNetwork', 'mormot2']),
    ('examples', 'sdk_admissions', ['LazDeskSDK']),
    ('examples', 'sdk_lab', ['LazDeskSDK', 'LazDeskCodecs', 'LazDeskLCL']),
    ('examples', 'sdk_recording_index', ['LazDeskEngine', 'LazDeskCodecs']),
    ('examples', 'embedded_opendirect', ['LazDeskSDK', 'LazDeskNetwork', 'mormot2']),
]


def node(parent, tag, value=None, **attrs):
    if value is not None:
        attrs['Value'] = str(value)
    return ET.SubElement(parent, tag, attrs)


def save(tree, path):
    ET.indent(tree, space='  ')
    ET.ElementTree(tree).write(path, encoding='utf-8', xml_declaration=True)


for name, (units, deps, platform_paths) in PACKAGES.items():
    x = ET.Element('CONFIG')
    p = node(x, 'Package', Version='5')
    node(p, 'Name', name)
    node(p, 'Type', 'RunTimeOnly')
    node(p, 'AutoUpdate', 'AsNeeded')
    node(p, 'Description', 'LazDesk runtime package')
    node(p, 'Version', Major='0', Minor='7', Release='0')

    opts = node(p, 'CompilerOptions')
    node(opts, 'Version', 11)
    paths = node(opts, 'SearchPaths')
    names = [u[1:] if u.startswith('@') else 'lazdesk.'+u for u in units]
    directories = {UNIT_PATHS[u].parent for u in names}
    directories.update(ROOT/'src/platform'/v for v in platform_paths)
    node(paths, 'OtherUnitFiles', ';'.join('../'+d.relative_to(ROOT).as_posix() for d in sorted(directories)))
    node(paths, 'UnitOutputDirectory', f'lib/{name}/$(TargetCPU)-$(TargetOS)')

    files = node(p, 'Files')
    for u in units:
        i = node(files, 'Item')
        name_u = u[1:] if u.startswith('@') else f'lazdesk.{u}'
        node(i, 'Filename', '../'+UNIT_PATHS[name_u].relative_to(ROOT).as_posix())
        node(i, 'UnitName', name_u)

    req = node(p, 'RequiredPkgs')
    for dep in deps:
        node(node(req, 'Item'), 'PackageName', dep)

    use = node(p, 'UsageOptions')
    node(use, 'UnitPath', '$(PkgOutDir)')
    node(use, 'IncludePath', '$(PkgIncPath)')
    save(x, ROOT / 'packages' / f'{name}.lpk')
    (ROOT/'packages'/f'{name}.pas').write_text(
        '{ Generated by tools/gen_projects.py. }\nunit '+name+';\n{$warn 5023 off}\ninterface\nuses\n  '+',\n  '.join(names)+';\nimplementation\nend.\n', encoding='utf-8')

import re

package_of = {('lazdesk.'+u if not u.startswith('@') else u[1:]): name
              for name,(units,_,_) in PACKAGES.items() for u in units}
known = {(rel,name): pkgs for rel,name,pkgs in PROJECTS}
programs = sorted((ROOT/'examples').rglob('*.lpr')) + sorted((ROOT/'applications').rglob('*.lpr'))
for program in programs:
    rel = program.parent.relative_to(ROOT).as_posix()
    name = program.stem
    dest = program.with_suffix('.lpi')
    if dest.exists():
        x = ET.parse(dest).getroot()
        p = x.find('ProjectOptions')
        req = p.find('RequiredPackages')
        pkgs = {e.get('Value') for e in req.findall('.//PackageName')} if req is not None else set()
        if req is not None: p.remove(req)
    else:
        x = ET.Element('CONFIG'); p = node(x,'ProjectOptions'); node(p,'Version',12)
        g=node(p,'General'); node(g,'Title',name); node(g,'SessionStorage','InProjectDir')
        node(node(g,'Flags'),'MainUnitHasCreateFormStatements','False')
        node(node(p,'BuildModes'),'Item',Name='Default',Default='True')
        i=node(node(p,'Units'),'Unit'); node(i,'Filename',name+'.lpr'); node(i,'IsPartOfProject','True')
        opts=node(x,'CompilerOptions'); node(opts,'Version',11); node(node(opts,'Target'),'Filename',name)
        node(node(opts,'SearchPaths'),'UnitOutputDirectory',f'lib/{name}/$(TargetCPU)-$(TargetOS)')
        pkgs=set(known.get((rel,name),[]))
    imports=program.read_text(encoding='utf-8-sig')
    imports=re.sub(r'\{[^}]*\}|\(\*.*?\*\)|//[^\n]*',' ',imports,flags=re.S)
    for block in re.findall(r'(?im)^\s*uses\s+([^;]+);',imports):
        for u in re.findall(r'\b(?:lazdesk\.[\w.]+|kvm_\w+|mormot\.[\w.]+)\b',block,re.I):
            if u.lower() in package_of: pkgs.add(package_of[u.lower()])
            if u.lower().startswith('mormot.'):pkgs.add('mormot2')
        if re.search(r'\b(Interfaces|Forms|Controls|ExtCtrls|StdCtrls|Dialogs)\b',block,re.I):pkgs.add('LCL')
    req=node(p,'RequiredPackages')
    for dep in sorted(pkgs):node(node(req,'Item'),'PackageName',dep)
    save(x,dest)
