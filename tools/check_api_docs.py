#!/usr/bin/env python3
"""Check declaration comments in conventional LazDesk interface sections.

This is a layout-aware inventory, not a Pascal parser. It deliberately omits
private members, record fields, implementation locals and conditional parsing.
"""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DECL = re.compile(r'^( *)(function|procedure|constructor|destructor|operator|property)\s+(\w+)\b', re.I)
TYPE = re.compile(r'^(  )(\w+)\s*=\s*(.*)')
TYPED_CONST = re.compile(r'^  (\w+)\s*:[^=]+?=')
VIS = re.compile(r'^  (public|protected|published|private|strict private|strict protected)\s*$', re.I)


def declarations(text):
    lines = text.splitlines()
    start = next((i for i, line in enumerate(lines) if line.strip().lower() == 'interface'), None)
    end = next((i for i, line in enumerate(lines) if line.strip().lower() == 'implementation'), None)
    if start is None or end is None:
        return
    section = owner = vis = ''
    for i in range(start + 1, end):
        line = lines[i]
        stripped = line.strip()
        low = stripped.lower()
        if not stripped or stripped.startswith(('//', '{', '(*')):
            continue
        if low in ('const', 'type', 'var', 'threadvar', 'uses'):
            section = low
            owner = vis = ''
            continue
        if owner and re.fullmatch(r'  end;.*', line, re.I):
            owner = vis = ''
            continue
        match = VIS.match(line)
        if owner and match:
            vis = match[1].lower()
            continue
        match = TYPE.match(line) if not owner else None
        if match and section in ('type', 'const'):
            name, desc = match[2], match[3]
            if (section == 'type' and
                    re.match(r'(?i)(?:packed\s+)?(?:class|interface|record|object)\b', desc) and
                    not re.search(r';\s*(?://.*)?$', desc)):
                owner = name
                vis = 'public' if re.match(r'(?i)(?:packed\s+)?(?:interface|record)', desc) else 'private'
            yield i, section, name, '', line
            continue
        match = TYPED_CONST.match(line) if section == 'const' and not owner else None
        if match:
            yield i, 'const', match[1], '', line
            continue
        match = DECL.match(line)
        if match and ((not owner and len(match[1]) == 0) or
                      (owner and len(match[1]) >= 4 and
                       vis in ('public', 'protected', 'strict protected', 'published'))):
            yield i, match[2].lower(), match[3], owner, line


def preceding(lines, i):
    indent = len(lines[i]) - len(lines[i].lstrip())
    j = i - 1
    while (j >= 0 and lines[j].lstrip().startswith('//') and
           len(lines[j]) - len(lines[j].lstrip()) == indent):
        j -= 1
    return j + 1, i


def main():
    paths = sorted([*(ROOT / 'src').rglob('*.pas'),
                    *(ROOT / 'examples').rglob('*.pas')])
    count = 0
    missing = []
    for p in paths:
        text = p.read_text(encoding='utf-8-sig')
        lines = text.splitlines()
        for i, kind, name, owner, line in declarations(text):
            count += 1
            first, _ = preceding(lines, i)
            if first == i or not lines[first].lstrip().startswith('///'):
                missing.append(f'{p.relative_to(ROOT)}:{i + 1}: {kind} {owner}.{name}')
    for item in missing:
        print('MISSING DOC:', item)
    print(f'{count} recognized interface declarations; {len(missing)} missing /// blocks')
    print('Scope: public/protected/interface routines, properties, top-level types/constants; not a Pascal parser.')
    return int(bool(missing))


if __name__ == '__main__':
    raise SystemExit(main())
