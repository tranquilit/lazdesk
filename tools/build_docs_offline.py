#!/usr/bin/env python3
"""Build a self-contained offline HTML export from MkDocs navigation/Markdown.

This is deliberately NOT MkDocs Material. It is an alternative renderer for
restricted environments; the genuine Material build uses mkdocs.yml.
"""
from pathlib import Path
import html
import json
import re
import shutil
import unicodedata
from urllib.parse import urlsplit, urlunsplit
import mistune
from pygments import highlight
from pygments.formatters import HtmlFormatter
from pygments.lexers import get_lexer_by_name, TextLexer
from pygments.util import ClassNotFound
import yaml

ROOT = Path(__file__).resolve().parents[1]
CONFIG = yaml.safe_load((ROOT/'mkdocs.yml').read_text())
DOC = ROOT/CONFIG['docs_dir']
SITE = ROOT/CONFIG['site_dir']
ESC = html.escape


def as_html(url):
    p = urlsplit(url)
    if not p.scheme and not p.netloc and p.path.endswith('.md'):
        return urlunsplit((p.scheme,p.netloc,p.path[:-3]+'.html',p.query,p.fragment))
    return url


def slug(text):
    text = html.unescape(re.sub(r'<[^>]+>', '', text))
    text = unicodedata.normalize('NFKD', text).encode('ascii','ignore').decode()
    return re.sub(r'[^a-z0-9_\- ]','',text.lower()).replace(' ','-').strip('-') or 'section'


class Renderer(mistune.HTMLRenderer):
    def __init__(self):
        super().__init__(escape=True)
        self.headings=[]
        self.ids=set()
    def heading(self,text,level,**attrs):
        base=slug(text); ident=base; n=1
        while ident in self.ids:
            ident=f'{base}_{n}';n+=1
        self.ids.add(ident)
        self.headings.append((level,ident,re.sub(r'<[^>]+>','',text)))
        return f'<h{level} id="{ident}">{text}<a class="anchor" aria-label="Link to section" href="#{ident}">#</a></h{level}>\n'
    def link(self,text,url,title=None):
        return super().link(text,as_html(url),title)
    def block_code(self,code,info=None):
        lang=(info or '').split()[0] if info else ''
        try: lexer=get_lexer_by_name(lang) if lang else TextLexer()
        except ClassNotFound: lexer=TextLexer()
        content=highlight(code,lexer,HtmlFormatter(nowrap=True))
        return f'<div class="codebox"><div class="codebar"><span>{ESC(lang or "text")}</span><button type="button" class="copy">Copy</button></div><pre><code>{content}</code></pre></div>\n'
    def block_html(self,html_text):
        if html_text.strip().startswith('<!--'): return ''
        return super().block_html(html_text)


def flatten(nav,parents=()):
    for node in nav:
        name,value=next(iter(node.items()))
        if isinstance(value,list): yield from flatten(value,parents+(name,))
        else: yield name,value,parents


def render_nav(nodes,current,prefix):
    out=['<ul>']
    for node in nodes:
        title,target=next(iter(node.items()))
        if isinstance(target,list):
            expanded=any(p==current for _,p,_ in flatten(target))
            out.append(f'<li><details{" open" if expanded else ""}><summary>{ESC(title)}</summary>{render_nav(target,current,prefix)}</details></li>')
        else:
            selected=' aria-current="page" class="current"' if target==current else ''
            out.append(f'<li><a href="{prefix}{as_html(target)}"{selected}>{ESC(title)}</a></li>')
    return ''.join(out)+'</ul>'

CSS='''
:root {color-scheme:light;--bg:#fff;--fg:#202b3c;--muted:#59687d;--line:#dce4ec;--soft:#f4f7fb;--accent:#2459a6;--header:#20334d;--code:#f1f5fa;--shadow:0 12px 30px #172a401c}
:root[data-theme=dark]{color-scheme:dark;--bg:#17212e;--fg:#e4e9f0;--muted:#b3c0d0;--line:#38495c;--soft:#202f41;--accent:#94bdf7;--header:#102031;--code:#f1f5fa;--shadow:0 12px 30px #0005}
*{box-sizing:border-box}html{scroll-padding-top:76px}body{margin:0;background:var(--bg);color:var(--fg);font:15px/1.65 system-ui,-apple-system,BlinkMacSystemFont,"Segoe UI",sans-serif}a{color:var(--accent);text-decoration:none}a:hover{text-decoration:underline}button,input{font:inherit}button{cursor:pointer}button:focus-visible,a:focus-visible,input:focus-visible,summary:focus-visible{outline:2px solid #6aa9ff;outline-offset:3px}.skip{position:absolute;top:-100px;left:8px;z-index:10;background:var(--bg);padding:10px}.skip:focus{top:0}.topbar{position:sticky;top:0;z-index:5;height:64px;background:var(--header);color:white;display:flex;align-items:center;gap:14px;padding:0 24px}.brand{color:#fff;font-size:17px;font-weight:650;letter-spacing:-.3px;white-space:nowrap}.version{color:#c3d6eb;font:12px/1.2 ui-monospace,monospace}.search-wrap{position:relative;margin-left:auto;width:min(34vw,440px)}.search-wrap input{width:100%;border:1px solid #51637a;border-radius:6px;padding:8px 12px;background:#ffffff13;color:#fff}.search-wrap input::placeholder{color:#d5deeb}.results{position:absolute;right:0;top:48px;width:min(90vw,540px);max-height:70vh;overflow:auto;background:var(--bg);color:var(--fg);border:1px solid var(--line);border-radius:8px;box-shadow:var(--shadow);padding:8px}.results[hidden]{display:none}.results a{display:block;padding:9px 10px;border-bottom:1px solid var(--line)}.results small{display:block;color:var(--muted);font-size:12px}.theme,.menu{border:1px solid #64748b;border-radius:5px;padding:5px 9px;background:transparent;color:#fff;white-space:nowrap}.menu{display:none}.layout{max-width:1600px;margin:auto;display:grid;grid-template-columns:270px minmax(0,1fr) 205px;gap:30px;padding:30px 24px 48px}.nav,.toc{position:sticky;top:84px;align-self:start;max-height:calc(100vh - 100px);overflow:auto;font-size:13px;scrollbar-width:thin}.nav{border-right:1px solid var(--line);padding-right:14px}.nav ul{list-style:none;padding-left:13px;margin:5px 0}.nav>ul{padding:0}.nav summary{font-weight:650;cursor:pointer;padding:7px 4px;color:var(--fg)}.nav a{display:block;padding:5px 7px;border-radius:5px;line-height:1.45;color:var(--muted)}.nav a.current{color:var(--accent);background:var(--soft);font-weight:650;border-left:3px solid var(--accent)}.nav small,.toc strong{color:var(--muted);text-transform:uppercase;letter-spacing:.08em;font-size:11px;display:block;margin:4px 0 12px}.toc{border-left:1px solid var(--line);padding-left:16px}.toc a{display:block;margin:6px 0;line-height:1.4;color:var(--muted)}.toc .level3{padding-left:12px}.crumb{font-size:12px;color:var(--muted);margin:0 0 14px;letter-spacing:.01em}.content{min-width:0;max-width:1000px}h1,h2,h3,h4{line-height:1.25;color:var(--fg);letter-spacing:-.025em;font-weight:650}h1{font-size:35px;margin:0 0 18px}h2{font-size:24px;margin:35px 0 14px;border-bottom:1px solid var(--line);padding-bottom:8px}h3{font-size:19px;margin:28px 0 10px}p{margin:10px 0 15px}p code,li code,td code{background:var(--soft);border:1px solid var(--line);padding:1px 4px;border-radius:4px;font-size:.88em;overflow-wrap:anywhere}code,pre{font-family:ui-monospace,SFMono-Regular,Consolas,"Liberation Mono",monospace}.anchor{color:var(--muted);opacity:0;margin-left:8px;font-size:.7em}h1:hover .anchor,h2:hover .anchor,h3:hover .anchor,.anchor:focus{opacity:1}.codebox{border:1px solid #d5dfec;border-radius:7px;overflow:hidden;margin:16px 0 22px;background:var(--code);color:#182438}.codebar{height:33px;padding:4px 12px;display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid #d5dfec;color:#4b617c;font-size:12px;background:#e8eef6}.copy{border:1px solid #bbc9d9;background:#fff;color:#2d4662;border-radius:4px;font-size:12px;padding:2px 9px}.codebox pre{padding:14px 16px;margin:0;overflow:auto;font-size:13px;line-height:1.55;tab-size:2}.table-scroll{overflow:auto;margin:15px 0 20px;border:1px solid var(--line);border-radius:7px}table{width:100%;border-collapse:collapse;font-size:13px;line-height:1.5}th{text-align:left;font-weight:650;background:var(--soft)}td,th{padding:10px 12px;vertical-align:top;border-bottom:1px solid var(--line)}tr:last-child td{border-bottom:0}tbody tr:hover{background:var(--soft)}blockquote{margin:18px 0;padding:12px 16px;border-left:3px solid #6388bb;background:var(--soft);border-radius:0 5px 5px 0}blockquote p:last-child{margin-bottom:0}footer{margin-top:42px;padding:18px 0 0;border-top:1px solid var(--line);font-size:12px;color:var(--muted)}.page-next{display:flex;justify-content:space-between;gap:18px;margin-top:30px;padding-top:12px;border-top:1px solid var(--line);font-size:13px}.page-next a{max-width:48%}.meta{font-size:11px;margin:8px 0;color:var(--muted)}
@media(max-width:1150px){.layout{grid-template-columns:235px minmax(0,1fr);gap:24px}.toc{display:none}}@media(max-width:760px){.topbar{padding:0 12px;gap:8px}.brand{font-size:15px}.version{display:none}.theme{font-size:12px}.search-wrap{width:auto;min-width:0;flex:1}.menu{display:inline-block;font-size:12px}.layout{display:block;padding:20px 16px}.nav{display:none;position:fixed;top:64px;left:0;bottom:0;z-index:4;width:min(88vw,320px);background:var(--bg);padding:16px;box-shadow:var(--shadow);max-height:none}.nav.open{display:block}h1{font-size:29px}h2{font-size:22px}table{min-width:420px}.search-wrap input{padding:6px;font-size:12px}.content{max-width:none}}@media print{.topbar,.nav,.toc,.copy,.page-next{display:none}.layout{display:block;padding:0}.content{max-width:none}.codebox pre{white-space:pre-wrap}a{color:inherit}}
'''
JS='''
(function(){
  const root=document.body.dataset.root||'';
  const input=document.getElementById('search'); const panel=document.getElementById('results');
  function search(){const query=input.value.trim().toLowerCase();panel.replaceChildren();if(!query){panel.hidden=true;return;}const words=query.split(/\\s+/); const items=(window.LD_SEARCH||[]).map(d=>{const title=d.title.toLowerCase(), text=d.text.toLowerCase();let score=0;for(const w of words){if(!title.includes(w)&&!text.includes(w))return null;score+=title.includes(w)?8:1;}return {d,score};}).filter(Boolean).sort((a,b)=>b.score-a.score).slice(0,14);panel.hidden=false;if(!items.length){const p=document.createElement('p');p.textContent='No matching pages';panel.append(p);return;}for(const {d} of items){const a=document.createElement('a');a.href=root+d.url;a.textContent=d.title;const s=document.createElement('small');const at=d.text.toLowerCase().indexOf(words[0]);s.textContent=d.text.slice(Math.max(0,at-45),Math.max(0,at-45)+150);a.append(s);panel.append(a);}}
  input.addEventListener('input',search);input.addEventListener('keydown',e=>{if(e.key==='Escape'){panel.hidden=true;input.blur();}if(e.key==='Enter'){const a=panel.querySelector('a');if(a)location.href=a.href;}});
  document.addEventListener('click',e=>{if(!e.target.closest('.search-wrap'))panel.hidden=true;});
  document.getElementById('menu').addEventListener('click',()=>{const nav=document.getElementById('nav');const open=nav.classList.toggle('open');document.getElementById('menu').setAttribute('aria-expanded',String(open));});
  const theme=document.getElementById('theme');function apply(mode){document.documentElement.dataset.theme=mode;theme.textContent=mode==='dark'?'Light':'Dark';}let mode='light';try{mode=localStorage.getItem('ld-docs-theme')||'light';}catch(e){}apply(mode);theme.addEventListener('click',()=>{mode=mode==='dark'?'light':'dark';apply(mode);try{localStorage.setItem('ld-docs-theme',mode);}catch(e){}});
  document.querySelectorAll('.copy').forEach(button=>button.addEventListener('click',async()=>{const text=button.closest('.codebox').querySelector('code').textContent;let ok=false;try{await navigator.clipboard.writeText(text);ok=true;}catch(e){const t=document.createElement('textarea');t.value=text;t.style.position='fixed';t.style.opacity='0';document.body.append(t);t.select();try{ok=document.execCommand('copy');}catch(e){}t.remove();}button.textContent=ok?'Copied':'Select code';setTimeout(()=>button.textContent='Copy',1800);}));
})();
'''


def main():
    pages=list(flatten(CONFIG['nav']))
    actual={p.relative_to(DOC).as_posix() for p in DOC.rglob('*.md')}
    listed=[p for _,p,_ in pages]
    if set(listed)!=actual or len(listed)!=len(set(listed)):
        raise SystemExit(f'Navigation mismatch: missing {actual-set(listed)}, extra {set(listed)-actual}')
    if SITE.exists():shutil.rmtree(SITE)
    SITE.mkdir()
    shutil.copytree(DOC/'assets',SITE/'assets')
    (SITE/'site.css').write_text(CSS+'\n'+HtmlFormatter().get_style_defs('.codebox'),encoding='utf-8')
    (SITE/'site.js').write_text(JS,encoding='utf-8')
    search=[]
    for i,(label,path,parents) in enumerate(pages):
        p=Path(path); prefix='../'*len(p.parent.parts)
        raw=(DOC/p).read_text(encoding='utf-8')
        renderer=Renderer()
        md=mistune.create_markdown(renderer=renderer,plugins=['table','strikethrough'])
        content=md(raw).replace('<table>','<div class="table-scroll"><table>').replace('</table>','</table></div>')
        title=html.unescape(renderer.headings[0][2]) if renderer.headings else label
        crumb=' / '.join((*parents,label))
        toc=''.join(f'<a href="#{ident}" class="level{level}">{text}</a>' for level,ident,text in renderer.headings if 2<=level<=3)
        def adjacent(index,direction):
            if not 0<=index<len(pages):return '<span></span>'
            t,q,_=pages[index];return f'<a href="{prefix}{as_html(q)}">{direction} {ESC(t)}</a>'
        nav=render_nav(CONFIG['nav'],path,prefix)
        document=f'''<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>{ESC(title)} | LazDesk Next</title><link rel="stylesheet" href="{prefix}site.css"></head><body data-root="{prefix}"><a class="skip" href="#content">Skip to content</a><header class="topbar"><button class="menu" id="menu" type="button" aria-controls="nav" aria-expanded="false">Menu</button><a class="brand" href="{prefix}index.html">LazDesk Next</a><span class="version">v0.3.9 · Developer docs</span><div class="search-wrap"><input type="search" id="search" placeholder="Search documentation…" aria-label="Search documentation" autocomplete="off"><div id="results" class="results" hidden></div></div><button id="theme" class="theme" type="button" aria-label="Toggle color theme">Dark</button></header><div class="layout"><nav class="nav" id="nav" aria-label="Documentation"><small>Documentation</small>{nav}</nav><main class="content" id="content"><div class="crumb">{ESC(crumb)}</div>{content}<div class="page-next">{adjacent(i-1,'←')}{adjacent(i+1,'Next:')}</div><footer>LazDesk Next v0.3.9 · Offline HTML export from the MkDocs Markdown sources (not Material). <a href="{prefix}technical/validation.html">Validation and limits</a>.</footer></main><aside class="toc" aria-label="On this page"><strong>On this page</strong>{toc}</aside></div><script src="{prefix}search-index.js"></script><script src="{prefix}site.js"></script></body></html>'''
        target=SITE/p.with_suffix('.html');target.parent.mkdir(parents=True,exist_ok=True);target.write_text(document,encoding='utf-8')
        plain=html.unescape(re.sub(r'<[^>]+>',' ',content));plain=re.sub(r'\s+',' ',plain).strip()
        search.append({'title':title,'url':p.with_suffix('.html').as_posix(),'text':plain})
    (SITE/'search-index.js').write_text('window.LD_SEARCH = '+json.dumps(search,ensure_ascii=True)+';\n',encoding='utf-8')
    (SITE/'OPEN-ME.txt').write_text('Open index.html in your browser. This is the offline HTML export of the LazDesk Next v0.3.9 developer documentation, not the genuine MkDocs Material build. No internet connection is needed. Example projects require the full source archive.\n')
    print(f'Generated {len(pages)} offline pages in {SITE}')

if __name__=='__main__':main()
