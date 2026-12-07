#!/usr/bin/env python3
"""Refresh exact API excerpts and source evidence in the authored developer guide."""
from pathlib import Path
import hashlib
import re
import shutil
import json

ROOT = Path(__file__).resolve().parents[1]
DOC = ROOT / 'developer-docs'
MARK = '<!-- BEGIN GENERATED API -->'
STOP = '<!-- END GENERATED API -->'
ROUTINE = re.compile(r'(?im)^(?:function|procedure|constructor|destructor)\s+([\w.]+)\b')
NAME = re.compile(r'(?i)\b(?:function|procedure|constructor|destructor)\s+(\w+)\b')


def api_excerpt(text):
    start = re.search(r'(?im)^interface\s*$', text).end()
    end = re.search(r'(?im)^implementation\s*$', text).start()
    lines = text[start:end].strip('\n').splitlines()
    result, private = [], False
    for line in lines:
        if line.strip() in ('private', 'strict private'):
            private = True
            result.append('  // Private implementation members omitted.')
            continue
        if private:
            if line.strip() in ('public', 'protected', 'strict protected', 'published', 'end;'):
                private = False
            else:
                continue
        result.append(line)
    return '\n'.join(result).strip(), text[:end].count('\n') + 1


def implementation_evidence(text, excerpt):
    # Textual evidence, not an exhaustive control-flow analysis. Keep only direct
    # status assignments/exits and explicitly raised exception types/literals.
    names = {m.lower() for m in NAME.findall(excerpt)}
    start = re.search(r'(?im)^implementation\s*$', text).end()
    routines = list(ROUTINE.finditer(text, start))
    evidence = []
    for i, match in enumerate(routines):
        name = match[1]
        if name.split('.')[-1].lower() not in names:
            continue
        body = text[match.end():routines[i+1].start() if i+1 < len(routines) else len(text)]
        statuses = sorted(set(re.findall(r'(?i)\b(?:Exit\s*\(\s*|Result\s*:=\s*)(ls[A-Z][a-z]+)\b', body)), key=str.lower)
        errors = sorted(set(re.findall(r'(?i)\braise\s+(\w+)\s*\.\s*Create\s*\(\s*(\'[^\n]*?\')?', body)))
        if not statuses and not errors:
            continue
        line = text[:match.start()].count('\n') + 1
        errs = '; '.join(x + (': ' + y.strip("'") if y else '') for x,y in errors)
        evidence.append((name,line,', '.join(statuses) or '—',errs or '—'))
    return evidence


def main():
    manifest = []
    for path in sorted((ROOT/'src').rglob('lazdesk.*.pas')):
        unit = path.stem.removeprefix('lazdesk.')
        dst = DOC/'reference'/f'{unit}.md'
        if not dst.exists(): raise SystemExit(f'Missing authored page: {unit}')
        raw = path.read_bytes()
        text = raw.decode('utf-8-sig')
        excerpt, line = api_excerpt(text)
        evidence = implementation_evidence(text, excerpt)
        source = f'../assets/source/{path.name}'
        generated = [MARK, '## Exact interface declarations', '',
            f'[Read the complete Pascal source]({source}) · interface ends before line {line}.', '',
            'Private class fields/helpers are omitted; public and protected declarations are retained. The source remains authoritative (including conditional compilation and property backing fields).', '',
            '```pascal', excerpt, '```', '']
        if evidence:
            generated += ['## Implementation evidence', '',
                'Direct status literals and explicit raises in matching implementation routines (including internal adapter implementations). This is a source inventory, **not an exhaustive result/exception list**: delegated calls, dependencies, allocations and I/O can return other statuses or raise. Line numbers refer to the full source linked above.', '',
                '| Implementation | Line | Direct status literals | Explicit raises |', '|---|---:|---|---|']
            for name,n,status,err in evidence:
                generated.append(f'| `{name}` | {n} | {status} | {err.replace("|", chr(92)+"|")} |')
            generated.append('')
        generated.append(STOP)
        base = dst.read_text(encoding='utf-8').split(MARK)[0].rstrip()
        dst.write_text(base+'\n\n'+'\n'.join(generated)+'\n', encoding='utf-8')
        target = DOC/'assets'/'source'/path.name
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(path,target)
        manifest.append({'unit':path.stem,'path':path.relative_to(ROOT).as_posix(),'sha256':hashlib.sha256(raw).hexdigest(),'lines':len(text.splitlines()),'evidence_rows':len(evidence)})
    for p in (ROOT/'examples').iterdir():
        if p.suffix in ('.lpi','.lpr','.pas'):
            dest=DOC/'assets'/'examples'/p.name; dest.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(p,dest)
    for p in (ROOT/'applications').glob('*/*'):
        if p.suffix in ('.lpi','.lpr'):
            dest=DOC/'assets'/'applications'/p.parent.name/p.name;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(p,dest)
    (DOC/'assets'/'source-manifest.json').write_text(json.dumps(manifest,indent=2)+'\n',encoding='utf-8')
    print(f'{len(manifest)} source snapshots, {sum(m["evidence_rows"] for m in manifest)} implementation evidence rows')

if __name__ == '__main__': main()
