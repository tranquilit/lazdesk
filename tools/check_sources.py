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
            if p.relative_to(ROOT).parts[0] not in ('developer-docs', 'site', 'build', '.dependencies')
            and 'backup' not in p.relative_to(ROOT).parts]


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
    if f.suffix == '.lpr':
        for inc in re.findall(r'(?i)\{\$I\s+([^}]+)\}',s):
            target = f.parent / inc.strip()
            if not target.is_file(): errors.append(f'{f.name}: missing include {inc}')
            else: s += '\n' + target.read_text(encoding='utf-8-sig')
    # Strip Pascal comments and directives. This is not a Pascal grammar or a
    # type checker, and conditional branches are not evaluated by the check.
    s = re.sub(r'\{[^}]*\}|\(\*.*?\*\)|//[^\n]*', ' ', s, flags=re.S)
    if f.suffix == '.pas':
        impl = re.search(r'(?im)^\s*implementation\s*$', s)
        if impl and re.search(r'(?im)^\s*begin\s*$', s[:impl.start()]):
            errors.append(f'{f.name}: executable body in interface section')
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
programs = {f.stem: f for f in examples.rglob('*.lpr')}
projects = {f.stem: f for f in examples.rglob('*.lpi')}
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


# Check that a package can see every Lazarus unit it directly imports.
for name, members in package_units.items():
    closure = dependency_closure({name})
    provided = set().union(*(package_units.get(dep,set()) for dep in closure))
    for unit in members:
        if unit in graph:
            for dep in graph[unit] - provided:
                errors.append(name + ': missing dependency for ' + unit + ' -> ' + dep)
# Exactly one package must own every public lazdesk.* unit.
for unit in graph:
    if sum(unit in members for members in package_units.values()) != 1:
        errors.append(unit + ': missing or duplicate package ownership')
if (ROOT/'vendor').exists() or not (ROOT/'LICENSE').is_file():
    errors.append('Repository layout or root license missing')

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

# Core may use OS file APIs and portable JPEG helpers, but not mORMot2/LCL
# or the native capture backend. JPEG remains available without Network.
core = ET.parse(ROOT / 'packages/LazDeskCore.lpk')
for el in core.findall('.//UnitName'):
    u = el.get('Value')
    content = units[u].read_text()
    if re.search(r'(?im)^\s*uses\s+[^;]*\b(mormot\.[\w.]+|Controls|Graphics|Forms|Interfaces|IntfGraphics|lazdesk\.platform\.native)\b', content):
        errors.append(u + ': network/GUI/capture adapter dependency in core')

# Catch the common FPC "Fields cannot appear after a method or property
# definition" regression in simple top-level class declarations. This is
# deliberately conservative (no nested types or conditional-branch parsing),
# not a substitute for compiling the packages with FPC.
def class_field_order(text):
    text = re.sub(r"'(?:(?:'')|[^'\n])*'", "''", text)
    text = re.sub(r'\{[^}]*\}|\(\*.*?\*\)|//[^\n]*',
                  lambda m: '\n' * m.group().count('\n'), text, flags=re.S)
    section = None
    method_seen = False
    parens = 0
    for number, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if re.match(r'^\w+\s*=\s*class(?:\s*\(|\s*$|\s+abstract\b)', line, re.I):
            section = line.split('=')[0].strip()
            method_seen = False
            parens = 0
            continue
        if section is None:
            continue
        if line.lower() == 'end;':
            section = None
            continue
        if not parens:
            if re.match(r'^(?:(?:strict )?(?:private|protected)|public|published|automated)\b', line, re.I):
                method_seen = False
            elif re.match(r'^(?:class\s+)?(?:procedure|function|constructor|destructor|property|operator)\b', line, re.I):
                method_seen = True
            elif (method_seen and line.endswith(';') and
                  re.match(r'^\w+(?:\s*,\s*\w+)*\s*:\s*[\w^]', line)):
                yield number, section, line
        parens = max(0, parens + line.count('(') - line.count(')'))

# Negative fixture: this exact declaration order is invalid in FPC 3.2.x.
assert list(class_field_order('TExample = class\nprivate\nprocedure P;\nF: Integer;\nend;'))
assert not list(class_field_order('TExample = class\nprivate\nprocedure P;\nprivate\nF: Integer;\nend;'))
for f in files:
    if f.relative_to(ROOT).parts[:2] == ('src', 'platform') and f.stem.startswith('kvm_'):
        continue
    for line, cls, field in class_field_order(f.read_text(encoding='utf-8-sig')):
        errors.append(f'{f.name}:{line}: {cls}: field after method/property: {field}')

# QueryInterface uses GUID identity, not the Pascal name. Duplicate GUIDs
# across otherwise unrelated interfaces are silent runtime type confusion.
interface_guids = {}
for f in (ROOT / 'src').rglob('lazdesk.*.pas'):
    source = f.read_text(encoding='utf-8-sig')
    for match in re.finditer(r"\b(\w+)\s*=\s*interface(?:\s*\([^)]*\))?\s*\[\s*'({[0-9a-fA-F-]{36}})'\s*\]", source, re.I):
        name, guid = match.groups()
        guid = guid.upper()
        label = f'{f.name}:{name}'
        if guid in interface_guids:
            errors.append(f'Duplicate interface GUID {guid}: {interface_guids[guid]} and {label}')
        else:
            interface_guids[guid] = label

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
print('PASS: conservative class field-order check (includes positive/negative fixtures).')
print(f'PASS: {len(interface_guids)} unique LazDesk interface GUIDs.')
print('NOT TESTED: general Pascal syntax, compilation, runtime behaviour, native platforms, security and performance.')
