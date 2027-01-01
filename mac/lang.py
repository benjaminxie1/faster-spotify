"""The app's languages. Texts are written in English in the Swift files; lang/CODE.strings holds each translation.
  python3 lang.py            check: nothing missing, unused or malformed. Exit 1 if anything is wrong.
  python3 lang.py keys       every text people see, and where
  python3 lang.py missing    what each language still needs, ready to paste
  python3 lang.py build DIR  check, then write DIR/CODE.lproj and DIR/Localizable.loctable, as macOS reads them (ui.sh does this)
                             While parts are being joined, JOINING=1 bash ui.sh names what is missing and English stands in.
A capitalised or spaced text in the Swift files counts as something people read. If it is not, add it to lang/not-text.txt."""
import os,re,shutil,sys,pathlib,plistlib
here=pathlib.Path(__file__).resolve().parent;folder=here/'lang'
# Plural forms each language needs for whole numbers (Unicode CLDR). Others: one and other. A form for millions falls back to other.
forms={'other':'ja ko zh-Hans zh-Hant vi id','one few many other':'ru uk pl','one few other':'cs ro'}
forms={c:f.split() for f,all in forms.items() for c in all.split()}
places=re.compile(r'%(?:(\d)\$)?(lld|@|%)')

def literals(t):
    """(offset, text, right after `tr(`) of every string in Swift source. \\(…) becomes \\0, and strings inside it count too."""
    out=[];i=0
    def string(i):
        start=i;i+=1;s=''
        if t.startswith('""',i):return t.index('"""',i+2)+3   # a block of text is code or a file, never a label
        while t[i]!='"':
            if t[i]=='\\':
                c=t[i+1]
                if c=='(':
                    i=code(i+2,')');s+='\0'
                elif c=='u':e=t.index('}',i);s+=chr(int(t[i+3:e],16));i=e+1
                else:s+={'n':'\n','t':'\t','0':' ','r':'\r'}.get(c,c);i+=2
            else:s+=t[i];i+=1
        out.append((start,s,t[:start].endswith('tr(')));return i+1
    def code(i,end=None):
        depth=0
        while i<len(t):
            c=t[i]
            if t.startswith('//',i):i=t.find('\n',i);i=len(t) if i<0 else i
            elif t.startswith('/*',i):i=t.index('*/',i)+2
            elif t.startswith('#/',i):i=t.index('/#',i+2)+2
            elif c=='"':i=string(i)
            elif end and c==end and not depth:return i+1
            else:depth+=(c=='(')-(c==')');i+=1
        return i
    code(0);return sorted(out)

def is_text(s):
    words=s.replace('\0','')
    if not re.search(r'[^\W\d_]',words):return False
    if ' ' not in words and re.match(r'''[-/._:%'"\d]''',words) or len(words)==1:return False   # options, paths, formats, keys
    return not (words[0]=='#' or re.fullmatch(r'[a-z][a-z0-9_.:/#?=&@,*\-]*',words) or re.fullmatch(r'[a-z]+(?:[A-Z][A-Za-z0-9]*)+:?',words) or re.match(r'(https?|ws|spotify):',words))

def swift():
    names=re.search(r'^swiftc .*',(here/'ui.sh').read_text(),re.M)[0]+' '.join(re.findall(r'^extras=.*',(here/'ui.sh').read_text(),re.M))
    return sorted({n for n in re.findall(r'\w+\.swift',names) if not re.search(r'Tests?\.swift|Soak|Bench',n)})
def found():
    """Every text: {key or pattern: [places]}"""
    all={}
    for n in swift():
        t=(here/n).read_text()
        for at,s,tr in literals(t):
            s=re.sub(r'  +([⌃⌥⇧⌘].*|[A-Z←→]|Esc)$','',s)   # "Lyrics  ⌘L": see hinted() in Lang.swift
            if tr and s or is_text(s):all.setdefault(s,[]).append(f'{n}:{t.count(chr(10),0,at)+1}')
    for n in ('Info.plist','ui.sh'):
        for k,s in usage((here/n).read_text()):all.setdefault(s,[]).append(n+' '+k)
    return all
def usage(t):return re.findall(r'(NS\w+UsageDescription)(?:</key><string>| -string ")([^<"]+)',t)

token=re.compile(r'\s*(?:/\*.*?\*/|//[^\n]*|"((?:[^"\\]|\\.)*)"|([a-z]+)|([={};]))',re.S)
def read(path,bad):
    """{key: text, or {form: text}}"""
    t=path.read_text();i=0;toks=[]
    while t[i:].strip():
        m=token.match(t,i)
        if not m:bad.append(f'{path.name}: cannot read line {t.count(chr(10),0,i)+1}');return {}
        i=m.end();s,word,sign=m.groups()
        if s is not None:toks.append(('s',re.sub(r'\\(.)',lambda m:{'n':'\n'}.get(m[1],m[1]),s)))
        elif word or sign:toks.append((word or sign,None))
    out={};i=0;kind=lambda n:toks[n][0] if n<len(toks) else None
    while i<len(toks):
        ok=kind(i)=='s' and kind(i+1)=='=';key=toks[i][1]
        if ok and kind(i+2)=='s' and kind(i+3)==';':v=toks[i+2][1];i+=4
        elif ok and kind(i+2)=='{':
            v={};i+=3
            while kind(i+1)=='=' and kind(i+2)=='s' and kind(i+3)==';':v[kind(i)]=toks[i+2][1];i+=4
            if kind(i)!='}' or kind(i+1)!=';':bad.append(f'{path.name}: broken plural {key!r}');return out
            i+=2
        else:bad.append(f'{path.name}: broken entry near {key!r}');return out
        if key in out:bad.append(f'{path.name}: {key!r} is there twice')
        out[key]=v
    return out
def parts(s):
    """Which value goes where, whatever the order: [(1,'@'),(2,'lld')]"""
    n=0;out=[]
    for at,kind in places.findall(s):
        if kind!='%':n+=1;out.append((int(at or n),kind))
    return sorted(set(out))
def languages(bad):return {p.stem:read(p,bad) for p in sorted(folder.glob('*.strings'))}
def lines(name):
    p=folder/name;return [l for l in p.read_text().split('\n') if l and not l.startswith('#')] if p.exists() else []

def match(texts,keys):
    """Ties texts with \\(…) in them to their key, where a number is %lld and anything else %@."""
    used={}
    for s,at in texts.items():
        if '\0' in s:
            r=re.compile('(?:%lld|%@)'.join(re.escape(x.replace('%','%%')) for x in s.split('\0')))
            hit=[k for k in keys if r.fullmatch(k)]
        else:hit=[s] if s in keys else []
        used[s]=hit
    return used

def check():
    bad=[];all=languages(bad);en=all.pop('en');texts=found();skip=set(lines('not-text.txt'))
    show=lambda s:s.replace('\0','\\(…)').replace('\r','\\r').replace('\n','\\n')
    keys=set().union(*all.values());used=match(texts,keys)
    for s,at in texts.items():
        if not used[s] and show(s) not in skip:bad.append(f'{at[0]}: no translation for {show(s)!r}')
    for s in skip-{show(s) for s in texts if not used[s]}:bad.append(f'not-text.txt: {s!r} is no longer in the source')
    live={k for hit in used.values() for k in hit};counted={k for k,v in en.items() if isinstance(v,dict)}
    for k in counted-live:bad.append(f'en: {k!r} is no longer used')
    for c,words in all.items():
        need=forms.get(c,['one','other'])
        for k in sorted(live-set(words)):bad.append(f'{c}: missing {k!r}')
        for k in sorted(set(words)-live):bad.append(f'{c}: {k!r} is no longer used')
        for k,v in words.items():
            if isinstance(v,dict)!=(k in counted):bad.append(f'{c}: {k!r} must {"" if k in counted else "not "}have plural forms');continue
            if isinstance(v,dict) and list(v)!=need:bad.append(f'{c}: {k!r} needs the forms {need}, has {list(v)}')
            for x in v.values() if isinstance(v,dict) else [v]:
                if not x.strip() or x!=x.strip():bad.append(f'{c}: empty or loose spaces in {k!r}')
                if parts(x)!=parts(k):bad.append(f'{c}: placeholders of {k!r} differ: {x!r}')
                if '%' in places.sub('',x) and '%' in k:bad.append(f'{c}: a lone % in {x!r}')
                if x.count('**')!=k.count('**'):bad.append(f'{c}: ** differs in {k!r}')
                if k.endswith('…')!=x.endswith('…'):bad.append(f'{c}: … differs in {k!r}')
                # Some texts pass through `tr` twice, so a translation must not be another text's English.
                if x in words and words[x]!=x and x!=k:bad.append(f'{c}: {k!r} becomes {x!r}, which is itself translated to {words[x]!r}')
    for l in lines('from-spotifast.txt'):
        k,_,where=l.partition('\t')
        if k not in live or not set(where.split())<=set(all):bad.append(f'from-spotifast.txt: {k!r} is out of date')
    return bad,f'PASS {len(all)+1} languages, {len(live)} texts each'

def build(out):
    wrong,_=check();joining=os.environ.get('JOINING')
    # One line for each text, not one for each language
    for l in dict.fromkeys(re.sub(r"^[\w-]+: (missing|(?='.*no longer))",r'\1',l) for l in wrong):print('warning:' if joining else 'error:',l,file=sys.stderr)
    if wrong and not joining:sys.exit('The languages are not complete, see lang.py. To go on in English: JOINING=1 bash ui.sh')
    bad=[];all=languages(bad);out=pathlib.Path(out)
    if bad:sys.exit('\n'.join(bad))   # a file that cannot be read
    names=dict(sum((usage((here/n).read_text()) for n in ('Info.plist','ui.sh')),[]))
    for old in out.glob('*.lproj'):shutil.rmtree(old)   # only now, so that a stop leaves the last app whole
    table={}   # all languages in one file, as macOS's own apps have it: half the size of one file each, since the English is there once
    for c,words in all.items():
        d=out/(c+'.lproj');d.mkdir(parents=True,exist_ok=True)
        plain={k:v for k,v in words.items() if isinstance(v,str) and v!=k and k not in names.values()}
        # The folder tells macOS the language is there; the permission texts in it are read by macOS itself.
        (d/'InfoPlist.strings').write_bytes(plistlib.dumps({k:words.get(s,s) for k,s in names.items()},fmt=plistlib.FMT_BINARY));table[c]=plain
        def rule(k,v):
            n=next(i for i,kind in parts(k) if kind=='lld')
            return {'NSStringLocalizedFormatKey':f'%{n}$#@n@','n':{'NSStringFormatSpecTypeKey':'NSStringPluralRuleType','NSStringFormatValueTypeKey':'lld',**{f:number(x) for f,x in v.items()}}}
        plain.update({k:rule(k,v) for k,v in words.items() if isinstance(v,dict)})
    (out/'Localizable.loctable').write_bytes(plistlib.dumps(table,fmt=plistlib.FMT_BINARY))
def number(s):
    """Inside a plural every value needs its number: %@ alone would mean the counted one."""
    n=iter(range(1,9));return places.sub(lambda m:m[0] if m[1] or m[2]=='%' else f'%{next(n)}${m[2]}',s)

what=sys.argv[1] if len(sys.argv)>1 else 'check'
if what=='check':bad,good=check();print('\n'.join(bad) or good);sys.exit(bool(bad))
elif what=='build':build(sys.argv[2])
elif what=='keys':
    for s,at in sorted(found().items(),key=lambda x:x[1]):print(at[0],repr(s.replace('\0','\\(…)')),sep='\t')
elif what=='missing':
    all=languages([]);texts=found();skip=set(lines('not-text.txt'));keys=set().union(*all.values());used=match(texts,keys)
    live={k for h in used.values() for k in h}|{s for s in texts if not used[s] and '\0' not in s and s not in skip}
    for c in sorted(all):
        if c!='en' and live-set(all[c]):print(f'\n// {c}');[print(f'"{k}" = "";') for k in sorted(live-set(all[c]))]
