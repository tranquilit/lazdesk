#!/usr/bin/env python3
"""Check the documentation's exact source snapshots and local HTML links."""
from pathlib import Path
from html.parser import HTMLParser
from urllib.parse import urlsplit, unquote
import hashlib
import json
import re

ROOT = Path(__file__).resolve().parents[1]
DOC = ROOT / 'developer-docs'
SITE = ROOT / 'site'

class Page(HTMLParser):
    def __init__(self, path):
        super().__init__(convert_charrefs=True)
        self.links=[]; self.ids=set()
        self.feed(path.read_text(encoding='utf-8'))
    def handle_starttag(self, tag, attrs):
        attrs=dict(attrs)
        if 'id' in attrs: self.ids.add(attrs['id'])
        for k in ('href','src'):
            if k in attrs and attrs[k] is not None: self.links.append(attrs[k])
    handle_startendtag=handle_starttag

manifest=json.loads((DOC/'assets/source-manifest.json').read_text())
expected={p.stem for p in (ROOT/'src').glob('lazdesk.*.pas')}
assert {m['unit'] for m in manifest} == expected
for m in manifest:
    n=m['unit']+'.pas'; data=(ROOT/'src'/n).read_bytes()
    assert hashlib.sha256(data).hexdigest()==m['sha256'], n
    assert (DOC/'assets/source'/n).read_bytes()==data, n
    assert (DOC/'reference'/(m['unit'].removeprefix('lazdesk.')+'.md')).exists(), n
for p in (ROOT/'examples').iterdir():
    if p.suffix in ('.lpi','.lpr','.pas'):
        assert (DOC/'assets/examples'/p.name).read_bytes()==p.read_bytes(), p
server=(ROOT/'applications/server/LazDeskNextServer.lpr').read_text()
options=set(re.findall(r"(?:Arg|Flag)\('([^']+)'",server))
config=(DOC/'guides/configuration.md').read_text()
assert all('--'+o in config for o in options), 'Missing server argument in option reference'
htmls={p.resolve():Page(p) for p in SITE.rglob('*.html')}
assert len(htmls) >= len(list(DOC.rglob('*.md'))), 'Missing HTML pages'
count=0; errors=[]
for p,page in htmls.items():
    for link in page.links:
        q=urlsplit(link)
        if q.scheme or q.netloc:continue
        target=(p.parent / unquote(q.path)).resolve() if q.path else p
        count+=1
        if not target.is_file() and not (target.is_dir() and (target/'index.html').is_file()):
            errors.append(f'{p.relative_to(SITE)}: missing {link}')
        elif q.fragment and target in htmls and unquote(q.fragment) not in htmls[target].ids:
            errors.append(f'{p.relative_to(SITE)}: missing anchor {link}')
if errors: raise SystemExit('\n'.join(errors))
print(f'PASS: {len(manifest)} source snapshots, {len(options)} server CLI options, exact example copies, {len(htmls)} HTML pages, {count} local links/anchors')
