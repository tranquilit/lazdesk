#!/usr/bin/env python3
"""Static structural checks only. Does not compile Pascal or prove correctness."""

import argparse
import ast
import re
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--mormot', type=Path)
args = parser.parse_args()

# Generated documentation contains read-only snapshots, not additional units.
def source_files(pattern):
    return [p for p in ROOT.rglob(pattern)
            if p.relative_to(ROOT).parts[0] not in ('developer-docs', 'site', 'build')]


files = source_files('*.pas') + source_files('*.lpr')
units = {f.stem.lower(): f for f in files if f.suffix == '.pas'}
external = (
    {f.stem.lower() for f in (args.mormot / 'src').rglob('*.pas')}
    if args.mormot else None
)
errors = []
graph = {u: set() for u in units if u.startswith('lazdesk.')}
refs = 0

for f in files:
    s = f.read_text(encoding='utf-8-sig', errors='replace')
    # Strip Pascal comments and directives. This is not a Pascal grammar or a
    # type checker, and conditional branches are not evaluated by the check.
    s = re.sub(r'\{[^}]*\}|\(\*.*?\*\)|//[^\n]*', ' ', s, flags=re.S)
    for block in re.findall(r'(?im)^\s*uses\s+([^;]+);', s):
        for name in re.findall(r'\b(?:lazdesk\.[\w.]+|kvm_\w+|mormot\.[\w.]+)\b', block, re.I):
            name = name.lower()
            refs += 1
            if name.startswith('mormot.'):
                if external is not None and name not in external:
                    errors.append(f'{f.name}: absent {name}')
            elif name not in units:
                errors.append(f'{f.name}: absent {name}')
            if f.stem.lower() in graph and name in graph:
                graph[f.stem.lower()].add(name)

seen = set()
active = set()


def visit(u):
    if u in active:
        errors.append('Dependency cycle: ' + u)
        return
    if u in seen:
        return
    active.add(u)
    for d in graph[u]:
        visit(d)
    active.remove(u)
    seen.add(u)


for u in graph:
    visit(u)

listed = set()
package_names = {f.stem for f in (ROOT / 'packages').glob('*.lpk')}
for f in [*source_files('*.lpk'), *source_files('*.lpi')]:
    x = ET.parse(f)
    for el in x.findall('.//Filename'):
        value = el.get('Value', '')
        if value.endswith(('.pas', '.lpr')):
            target = (f.parent / value).resolve()
            if not target.is_file():
                errors.append(f'{f.name}: missing {value}')
            if f.suffix == '.lpk':
                listed.add(target.stem.lower())
    for el in x.findall('.//PackageName'):
        value = el.get('Value')
        if value not in package_names | {'mormot2', 'LCL'}:
            errors.append(f'{f.name}: unknown package {value}')

if set(graph) - listed:
    errors.append('Units not in LPK: ' + str(set(graph) - listed))

# Each example is an IDE project, not just a loose program. Check that the
# explicit Lazarus dependencies cover its direct imports and that project
# outputs cannot conflict with those of another example in the same folder.
examples = ROOT / 'examples'
programs = {f.stem: f for f in examples.glob('*.lpr')}
projects = {f.stem: f for f in examples.glob('*.lpi')}
if programs.keys() != projects.keys():
    errors.append('Unpaired example .lpr/.lpi: ' +
                  str(sorted(programs.keys() ^ projects.keys())))
package_units = {}
package_deps = {}
for f in (ROOT / 'packages').glob('*.lpk'):
    x = ET.parse(f)
    package_units[f.stem] = {el.get('Value', '').lower()
                             for el in x.findall('.//UnitName')}
    package_deps[f.stem] = {el.get('Value') for el in x.findall('.//PackageName')}


def dependency_closure(names):
    result = set(names)
    pending = list(names)
    while pending:
        for dep in package_deps.get(pending.pop(), set()) - result:
            result.add(dep)
            pending.append(dep)
    return result


outputs = set()
for name, path in projects.items():
    x = ET.parse(path)
    declared = {el.get('Value') for el in x.findall('.//PackageName')}
    available = dependency_closure(declared)
    supplied = set().union(*(package_units.get(dep, set()) for dep in available))
    main = x.find('./ProjectOptions/Units/Unit/Filename')
    if main is None or main.get('Value') != name + '.lpr':
        errors.append(name + ': incorrect main program')
    output = x.find('./CompilerOptions/SearchPaths/UnitOutputDirectory')
    if output is None or not output.get('Value') or output.get('Value') in outputs:
        errors.append(name + ': missing or shared example unit output directory')
    else:
        outputs.add(output.get('Value'))
    if name not in programs:
        continue
    source = programs[name].read_text(encoding='utf-8-sig')
    source = re.sub(r'\{[^}]*\}|\(\*.*?\*\)|//[^\n]*', ' ', source, flags=re.S)
    imports = re.findall(r'(?im)^\s*uses\s+([^;]+);', source)
    for block in imports:
        for unit in re.findall(r'\b(?:lazdesk|mormot)\.[\w.]+\b', block, re.I):
            unit = unit.lower()
            if unit.startswith('lazdesk.') and unit not in supplied:
                errors.append(name + ': no declared package supplies ' + unit)
            elif unit.startswith('mormot.') and 'mormot2' not in available:
                errors.append(name + ': missing mormot2 package dependency')
        if re.search(r'\b(Interfaces|Forms|Controls|ExtCtrls|StdCtrls|Dialogs)\b', block, re.I) and 'LCL' not in available:
            errors.append(name + ': missing LCL package dependency')

core = ET.parse(ROOT / 'packages/LazDeskCore.lpk')
for el in core.findall('.//UnitName'):
    u = el.get('Value')
    s = units[u].read_text()
    if re.search(r'\b(kvm_\w+|mormot\.[\w.]+)\b', s, re.I):
        errors.append(u + ': external adapter in core')
    if re.search(r'(?im)^\s*uses\s+[^;]*\b(Controls|Graphics|Forms|Interfaces|Windows|IntfGraphics)\b', s):
        errors.append(u + ': platform/GUI dependency in core')

for f in source_files('*.py'):
    ast.parse(f.read_text(), filename=str(f))
for u in ['kvm_server', 'kvm_view_form', 'kvm_desktop']:
    if u in units:
        errors.append('Monolithic upstream unit included: ' + u)

if errors:
    raise SystemExit('\n'.join(errors))

print(f'PASS: {len(graph)} new units; {len(files)} Pascal source/program files; '
      f'{refs} checked internal/external unit references; {len(package_names)} packages.')
print('PASS: package/project paths, new-unit dependency graph, core isolation, Python syntax.')
print(f'PASS: {len(projects)} paired Lazarus example projects, package coverage and isolated outputs.')
print('NOT TESTED: Pascal syntax, compilation, runtime behaviour, native platforms, security and performance.')
