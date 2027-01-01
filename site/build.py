#!/usr/bin/env python3
"""Builds the website from pages/*.md and home.html, with nothing to install: python3 site/build.py NEW_FOLDER
Knows the Markdown these pages use: headings, paragraphs, lists, tables, code, links, bold. Stops on a link that leads nowhere."""
import html,os,re,shutil,sys
here=os.path.dirname(os.path.abspath(__file__));out=sys.argv[1]
site='https://benjaminxie1.github.io/faster-spotify';base=os.environ.get('BASE','/faster-spotify')
slug=lambda t:re.sub(r'[^a-z0-9]+','-',re.sub(r'<[^>]*>','',t).lower()).strip('-')
def inline(t):
    kept=[]
    def keep(m):kept.append('<code>'+html.escape(m[1],False)+'</code>');return f'\0{len(kept)-1}\0'
    t=html.escape(re.sub(r'`([^`]+)`',keep,t),False)
    t=re.sub(r'\[([^\]]+)\]\(([^)]+)\)',lambda m:f'<a href="{base+m[2] if m[2].startswith("/") else m[2]}">{m[1]}</a>',t)
    return re.sub('\0(\\d+)\0',lambda m:kept[int(m[1])],re.sub(r'\*\*(.+?)\*\*',r'<strong>\1</strong>',t))
def markdown(s):
    o=[]
    for b in re.findall(r'```.*?```|(?:(?!\n\n|```).)+',s,re.S):
        b=b.strip('\n')
        if not b.strip():continue
        if b.startswith('```'):o.append('<pre><code>'+html.escape(b.split('\n',1)[1].rsplit('\n',1)[0],False)+'</code></pre>');continue
        lines=b.split('\n')
        if m:=re.match(r'(#{2,3}) (.*)',b):n=len(m[1]);o.append(f'<h{n} id="{slug(m[2])}">{inline(m[2])}</h{n}>');assert len(lines)==1,b
        elif lines[0].startswith('|'):
            rows=[[inline(c.strip()) for c in l.strip('|').split('|')] for l in lines if not re.match(r'\|[-| ]+$',l)]
            o.append('<table><tr>'+''.join(f'<th>{c}</th>' for c in rows[0])+'</tr>'+''.join('<tr>'+''.join(f'<td>{c}</td>' for c in r)+'</tr>' for r in rows[1:])+'</table>')
        elif re.match(r'- |\d+\. ',lines[0]):
            t='ul' if b[0]=='-' else 'ol';o.append(f'<{t}>'+''.join('<li>'+inline(re.sub(r'^(- |\d+\. )','',l))+'</li>' for l in lines)+f'</{t}>')
        else:o.append('<p>'+inline(' '.join(lines))+'</p>')
    return '\n'.join(o)
pages=[]
for f in os.listdir(here+'/pages'):
    head,body=open(f'{here}/pages/{f}').read().split('\n\n',1)
    p=dict(l.split(': ',1) for l in head.split('\n'));p.update(path='/'+f[:-3]+'/',body=markdown(body));pages.append(p)
pages.sort(key=lambda p:int(p['order']));layout=open(here+'/layout.html').read()
def write(path,**k):
    s=layout
    for a,b in dict(k,base=base,site=site,path=path).items():s=s.replace('{{'+a+'}}',b)
    assert '{{' not in s,path;os.makedirs(out+path,exist_ok=True);open(out+path+'index.html','w').write(s)
os.makedirs(out);shutil.copytree(here+'/assets',out+'/assets');shutil.copy(here+'/install.sh',out);open(out+'/.nojekyll','w').close()
about='A small, fast native Mac app for Spotify Premium.'
write('/',content=open(here+'/home.html').read().replace('{{base}}',base),title='Faster Spotify',headtitle='Faster Spotify: a small native Mac app',description=about)
for p in pages:
    side=''.join(f'<a href="{base}{q["path"]}"'+(' aria-current="page"' if q is p else '')+f'>{q["title"]}</a>' for q in pages)
    write(p['path'],content=f'<div class="page"><aside aria-label="Guides">{side}</aside><article><h1>{p["title"]}</h1>\n{p["body"]}</article></div>',title=p['title'],headtitle=p['title']+' · Faster Spotify',description=p['description'])
bad=0
for d,_,fs in os.walk(out):
    for f in fs:
        if not f.endswith('.html'):continue
        s=open(d+'/'+f).read()
        for u in re.findall(r'(?:href|src)="([^"]+)"',s):
            if u.startswith('http') and not u.startswith(site) or u.startswith('mailto'):continue
            u,_,mark=u.replace(site,base,1).partition('#');t=(out+u[len(base):]) if u else d+'/'+f
            if t.endswith('/'):t+='index.html'
            if not os.path.isfile(t) or mark and f'id="{mark}"' not in open(t).read():bad+=1;print('BROKEN',d+'/'+f,u,mark)
print('FAIL' if bad else 'PASS',len(pages)+1,'pages');sys.exit(bool(bad))
