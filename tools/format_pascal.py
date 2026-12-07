#!/usr/bin/env python3
"""Conservative LazDesk source layout normalizer (not a Pascal compiler).

Only whitespace is changed, outside literals/comments/directives. No identifier
renaming, expression rewriting, import reordering or conditional evaluation.
The before/after token stream is verified for each file before writing.
"""
import argparse
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE_DIRS = ('src', 'applications', 'examples', 'tests', 'benchmarks', 'packages')
# Preserve compiler directives, strings, and comment bodies as indivisible tokens.
LEX = re.compile(r"(?P<space>\s+)|(?P<string>'(?:''|[^'])*')|(?P<brace>\{[^}]*\})|"
                 r"(?P<parencomment>\(\*.*?\*\))|(?P<comment>//[^\r\n]*)|"
                 r"(?P<word>[A-Za-z_][A-Za-z_0-9]*)|(?P<number>\$[0-9a-fA-F]+|%[01]+|&[0-7]+|\d+(?:\.(?!\.)\d+)?(?:[eE][+-]?\d+)?)|"
                 r"(?P<symbol>:=|<=|>=|<>|\.\.|\*\*|\+=|-=|\*=|/=|[^\s])", re.S)


def tokens(text, comments=True):
    return [(m.lastgroup, m.group()) for m in LEX.finditer(text)
            if m.lastgroup != 'space' and (comments or m.lastgroup not in
                ('comment', 'brace', 'parencomment') or m.group().startswith( ('{$', '(*$')))]


def paths(root=ROOT):
    return sorted(p for d in SOURCE_DIRS for p in (root/d).rglob('*')
                  if p.suffix.lower() in ('.pas', '.lpr', '.inc') and 'backup' not in p.parts)


def normal_line(line, depth):
    """Split compressed statements without changing tokens or their order.

    Existing multiline indentation is the anchor. Do not infer cross-branch
    grammar through conditional directives; leave those lines to their author.
    """
    indent = len(line) - len(line.lstrip(' '))
    # Keep directives, multiline comments, and GUID attributes untouched.
    if not line.strip() or line.lstrip().startswith(('//', '{', '(*', "['{")):
        return [line]
    ts = list(LEX.finditer(line))
    ts = [m for m in ts if m.lastgroup != 'space']
    if not ts or any(m.lastgroup in ('brace','parencomment') for m in ts):
        return [line]
    tail = ''
    if ts[-1].lastgroup == 'comment':
        tail = ts.pop().group()
    if not ts:
        return [line]
    # Spacing: commas and binary assignment/comparison only; do not alter
    # unary signs, pointer/address operators, generic syntax or char literals.
    vals = [m.group() for m in ts]
    gaps = [line[ts[i-1].end():m.start()] if i else '' for i,m in enumerate(ts)]
    for i, v in enumerate(vals):
        if i and v in (',', ';', ')', ']'):
            gaps[i] = ''
        if i and vals[i-1] == ',':
            gaps[i] = ' '
        if i and (v in (':=', '<>', '<=', '>=', '=', '<', '>', '*', '/') or
                  vals[i-1] in (':=', '<>', '<=', '>=', '=', '<', '>', '*', '/')):
            gaps[i] = ' '
        if i and v == ':' and vals[i-1] not in ('+', '-'):
            gaps[i] = ''
        if i and vals[i-1] == ':':
            gaps[i] = ' '
        # Do not add spaces within negative numbers, unary operators or ranges.
        if i and v in ('+', '-') and (ts[i-1].lastgroup in ('word', 'number', 'string') or
                                     vals[i-1] in (')', ']', '^')) and vals[i-1].lower() not in (
                                         'not', 'then', 'else', 'do', 'of', 'div', 'mod', 'shl', 'shr', 'and', 'or', 'xor'):
            gaps[i] = ' '
            if i+1 < len(vals):
                gaps[i+1] = ' '
    # This line is in an argument list. Keep the existing continuation layout.
    # Add a space following inline parameter separators, never split them here.
    if depth:
        for i in range(1,len(vals)):
            if vals[i-1] == ';':
                gaps[i] = ' '
        return [' '*indent + ''.join(g+v for g,v in zip(gaps,vals)) + ('  '+tail if tail else '')]
    first = vals[0].lower()
    declaration = first in ('function','procedure','constructor','destructor','operator','property','unit','program','library')
    if declaration:
        for i in range(1,len(vals)):
            if vals[i-1] == ';':
                gaps[i] = ' '
        rendered=' '*indent + ''.join(g+v for g,v in zip(gaps,vals)) + ('  '+tail if tail else '')
        # The historical source has a few compressed visibility sections.
        # Split only a complete declaration followed by an explicit section.
        match=re.search(r'; (private|protected|public|published) (?=(?:function|procedure|constructor|destructor|property)\s)',rendered,re.I)
        if match and not tail:
            return [rendered[:match.start()+1], ' '*max(0,indent-2)+match[1], ' '*indent+rendered[match.end():]]
        return [rendered]
    # Track structural blocks within this one line. Existing lines that were
    # already expanded retain their indentation, except trailing whitespace.
    out = []
    current = ''
    level = indent
    stack = [('try', indent)] if first in ('finally', 'except') else []
    par = 0
    single = None
    # Inline var/const blocks are declarations, not executable statements.
    decl = first in ('var','const','type','threadvar') and len(vals)>1
    def emit():
        nonlocal current
        if current.strip():
            out.append(' '*max(0,level)+current.strip())
        current = ''
    for i,v in enumerate(vals):
        low=v.lower()
        nxt=vals[i+1].lower() if i+1<len(vals) else ''
        prev=vals[i-1].lower() if i else ''
        if v in ('(', '['): par+=1
        elif v in (')',']'): par-=1
        top=par==0
        if decl and i==0:
            current=v; emit(); level+=2; continue
        # No splitting inside formal parameters, sets, array indexes or typed
        # constants. "end" in record/object declarations is not a statement.
        if top and not decl and low in ('end','finally','except','until') and current:
            emit()
        if top and not decl and low in ('end','finally','except','until') and stack:
            kind,old=stack[-1]
            if low in ('finally','except') and kind=='try':
                level=old
            elif low=='until' and kind=='repeat':
                stack.pop(); level=old
            elif low=='end':
                stack.pop(); level=old
        if top and not decl and low=='else' and current:
            emit()
        if top and not decl and low=='else' and single is not None:
            level=single; single=None
        # Align the begin with the controlling if/for/do, not its body.
        if top and not decl and low in ('begin','try','repeat'):
            if current:
                emit()
            if single is not None and prev in ('then','do','else'):
                level=single; single=None
            stack.append((low,level))
            current=v; emit(); level+=2; continue
        if not current:
            current=v
        else:
            current+=gaps[i]+v
        if not top:
            continue
        if not decl and low in ('finally','except'):
            emit(); level+=2; continue
        if not decl and low in ('then','do','else') and nxt and nxt not in (';',) and not (low=='else' and nxt=='if'):
            emit()
            single=level
            if nxt not in ('begin','try','repeat'):
                level+=2
            continue
        if v==';' and i+1<len(vals):
            # Keep visibility/method directives next to the declaration.
            if nxt in ('virtual','override','overload','abstract','reintroduce','inline','cdecl','stdcall','external','forward','deprecated','static','safecall','assembler','register','pascal','platform','message','varargs','name','index'):
                continue
            emit()
            if single is not None:
                level=single; single=None
    emit()
    if tail and out:
        out[-1]+='  '+tail
    return out or [line]


def format_text(text):
    # Whole-file lexing keeps lines inside multiline comments intact, and
    # permits detection of argument-list continuations.
    original=text
    text=text.replace('\r\n','\n').replace('\r','\n')
    # Expand only straightforward uses lists. Conditional uses keep their
    # original grouping and directives.
    def uses(m):
        body=m[2]
        if any(c in body for c in ('{','(*','//',"'")):
            return m[0]
        items=[x.strip() for x in body.split(',')]
        if not all(re.fullmatch(r'[A-Za-z_][\w.]*',x) for x in items):
            return m[0]
        return m[1]+'uses\n'+',\n'.join('  '+x for x in items)+';'
    text=re.sub(r'(?im)^([ ]*)uses\s+([^;]+);',uses,text)
    protected=set(); depth_by_line={}; depth=0; lineno=0; pos=0
    for m in LEX.finditer(text):
        a=lineno; b=a+m.group().count('\n')
        if b>a:
            for k in range(a+1,b+1): depth_by_line.setdefault(k,depth)
            if m.lastgroup not in ('space',): protected.update(range(a,b+1))
        if m.lastgroup=='symbol':
            if m.group() in ('(', '['): depth+=1
            elif m.group() in (')',']'): depth=max(0,depth-1)
        lineno=b
    output=[]
    for i,line in enumerate(text.split('\n')):
        if i in protected:
            output.append(line); continue
        if '\t' in line[:len(line)-len(line.lstrip())]:
            line=line.expandtabs(2)
        line=line.rstrip()
        output.extend(normal_line(line,depth_by_line.get(i,0)))
    # Separate consecutive implementation routines (not class declarations).
    spaced=[]
    for line in output:
        if re.match(r'^(function|procedure|constructor|destructor|operator)\s',line,re.I) and spaced and re.match(r'^end;\s*(?://.*)?$',spaced[-1],re.I):
            spaced.append('')
        spaced.append(line)
    formatted='\n'.join(spaced).rstrip('\n')+'\n'
    if tokens(original)!=tokens(formatted):
        # Never silently accept a changed lexeme. This also protects compiler
        # directives and comments; only layout changes are allowed.
        raise ValueError('non-whitespace token change')
    return formatted


def main():
    ap=argparse.ArgumentParser(); ap.add_argument('--check',action='store_true'); args=ap.parse_args()
    changed=[]; skipped=[]
    for p in paths():
        raw=p.read_bytes(); text=raw.decode('utf-8-sig')
        try: new=format_text(text)
        except ValueError as e:
            skipped.append((p.relative_to(ROOT),str(e))); continue
        if new!=text or raw.startswith(b'\xef\xbb\xbf'):
            changed.append(p.relative_to(ROOT))
            if not args.check: p.write_text(new,encoding='utf-8',newline='\n')
    print(f'{len(paths())} Pascal source files; {len(changed)} changed; {len(skipped)} refused')
    for p,why in skipped: print(f'REFUSED {p}: {why}')
    if args.check:
        for p in changed: print(f'NEEDS FORMAT {p}')
    return int(bool(skipped or (args.check and changed)))

if __name__=='__main__': raise SystemExit(main())
