# The reference for exp2/logic: python3 ref.py < commands
import sys,re,math
from decimal import Decimal,ROUND_HALF_UP
class E(str): pass
EMPTY=None
def fmt(v):
    if v is EMPTY: return ''
    if isinstance(v,bool): return 'TRUE' if v else 'FALSE'
    if isinstance(v,float):
        d=Decimal(repr(v)).quantize(Decimal('0.000001'),ROUND_HALF_UP); s=format(d,'f').rstrip('0').rstrip('.')
        return '0' if s in('-0','') else s
    return str(v)
TOK=re.compile(r'\s*(?:(?P<num>\d+(?:\.\d+)?)|(?P<str>"(?:[^"]|"")*")|(?P<name>[A-Za-z]+\d*)|(?P<op><>|<=|>=|[-+*/^&=<>(),:]))')
class Parse(Exception): pass
def toks(s):
    s=s.rstrip(); i=0; out=[]
    while i<len(s):
        m=TOK.match(s,i)
        if not m: raise Parse
        k=m.lastgroup; t=m[k]; out.append([k,t.upper() if k=='name' else t]); i=m.end()
    return out
def iscell(t): return re.fullmatch(r'[A-Z][1-9]\d?',t) is not None
def cell(t): return (int(t[1:]),ord(t[0])-65)
def name(c): return chr(65+c[1])+str(c[0])
def rng(a,b):
    return [(r,c) for r in range(min(a[0],b[0]),max(a[0],b[0])+1) for c in range(min(a[1],b[1]),max(a[1],b[1])+1)]
class P:
    def __init__(s,t): s.t=t; s.i=0
    def peek(s): return s.t[s.i][1] if s.i<len(s.t) else None
    def kind(s): return s.t[s.i][0] if s.i<len(s.t) else None
    def eat(s,x=None):
        if s.i>=len(s.t) or (x is not None and (s.peek()!=x or s.kind()!='op')): raise Parse
        s.i+=1; return s.t[s.i-1][1]
    def isop(s,*o): return s.kind()=='op' and s.peek() in o
    def top(s):
        e=s.cmp()
        if s.i!=len(s.t): raise Parse
        return e
    def cmp(s):
        a=s.cat()
        if s.isop('=','<>','<','<=','>','>='): o=s.eat(); return ('bin',o,a,s.cat())
        return a
    def left(s,ops,nxt):
        a=nxt()
        while s.isop(*ops): o=s.eat(); a=('bin',o,a,nxt())
        return a
    def cat(s): return s.left('&',s.add)
    def add(s): return s.left('+-',s.mul)
    def mul(s): return s.left('*/',s.neg)
    def neg(s):
        if s.isop('-'): s.eat(); return ('neg',s.neg())
        return s.pow()
    def pow(s):
        a=s.atom()
        if s.isop('^'):
            s.eat(); return ('bin','^',a,s.neg())
        return a
    def atom(s):
        k,t=s.kind(),s.peek()
        if k=='num': s.eat(); return ('lit',float(t))
        if k=='str': s.eat(); return ('lit',t[1:-1].replace('""','"'))
        if k=='name':
            s.eat()
            if s.isop('('):
                s.eat(); a=[]
                if not s.isop(')'):
                    a.append(s.arg())
                    while s.isop(','): s.eat(); a.append(s.arg())
                s.eat(')')
                if re.search(r'\d',t): raise Parse
                return ('fn',t,a)
            if t in('TRUE','FALSE'): return ('lit',t=='TRUE')
            if iscell(t): return ('cell',cell(t))
            raise Parse
        if s.isop('('): s.eat(); e=s.cmp(); s.eat(')'); return e
        raise Parse
    def arg(s):
        if s.kind()=='name' and iscell(s.peek()) and s.i+1<len(s.t) and s.t[s.i+1]==['op',':']:
            a=s.eat(); s.eat(':'); b=s.eat()
            if not iscell(b): raise Parse
            return ('range',cell(a),cell(b))
        return s.cmp()
AGG=('SUM','AVERAGE','MIN','MAX','COUNT'); N={'IF':3,'ROUND':2,'ABS':1,'LEN':1}
def walk(e):
    yield e
    for x in e[1:]:
        if isinstance(x,tuple) and x and isinstance(x[0],str): yield from walk(x)
        if isinstance(x,list):
            for y in x: yield from walk(y)
def static(e):
    fs=[x for x in walk(e) if x[0]=='fn']
    if any(f[1] not in AGG and f[1] not in N for f in fs): return E('#NAME?')
    for f in fs:
        if f[1] in AGG:
            if not f[2]: return E('#ARGS!')
        elif len(f[2])!=N[f[1]] or any(a[0]=='range' for a in f[2]): return E('#ARGS!')
def deps(e):
    d=set()
    for x in walk(e):
        if x[0]=='cell': d.add(x[1])
        if x[0]=='range': d|=set(rng(x[1],x[2]))
    return d
class Cell:
    def __init__(s,raw):
        s.toks=None; s.expr=None; s.err=None; s.deps=set(); raw=raw.strip()
        if re.fullmatch(r'-?\d+(\.\d+)?',raw): s.src=raw; s.val=float(raw)
        elif re.fullmatch(r'"([^"]|"")*"',raw): s.val=raw[1:-1].replace('""','"'); s.src=raw
        elif raw.upper() in('TRUE','FALSE'): s.val=raw.upper()=='TRUE'; s.src=raw.upper()
        elif raw.startswith('='):
            try: s.toks=toks(raw[1:]); s.expr=P(s.toks).top()
            except Parse: s.toks=None; s.err=E('#PARSE!'); s.src=raw; return
            s.err=static(s.expr)
            if not s.err: s.deps=deps(s.expr)
            s.src='='+''.join(t for _,t in s.toks)
        else: s.val=raw; s.src='"'+raw.replace('"','""')+'"'
def num(v):
    if v is EMPTY: return 0.0
    if isinstance(v,bool): return 1.0 if v else 0.0
    if isinstance(v,float): return v
    raise Err(v if isinstance(v,E) else E('#VALUE!'))
class Err(Exception):
    def __init__(s,e): s.e=e
def boolean(v):
    if v is EMPTY: return False
    if isinstance(v,bool): return v
    if isinstance(v,float): return v!=0
    raise Err(v if isinstance(v,E) else E('#VALUE!'))
def ok(x):
    if isinstance(x,complex) or math.isinf(x) or math.isnan(x): raise Err(E('#VALUE!'))
    return float(x)
class Sheet:
    def __init__(s,cells): s.c=cells; s.memo={}; s.cyc=s.cycles()
    def reach(s,c):
        seen=set(); st=[c]
        while st:
            for d in (s.c[st.pop()].deps if True else ()):
                if d in s.c and d not in seen: seen.add(d); st.append(d)
        return seen
    def cycles(s):
        r={c:s.reach(c) for c in s.c}; own={c for c in s.c if c in r[c]}
        return {c for c in s.c if c in own or r[c]&own}
    def value(s,c):
        if c not in s.c: return EMPTY
        if c in s.cyc: return E('#CYCLE!')
        if c not in s.memo:
            x=s.c[c]
            if x.err: v=x.err
            elif x.expr:
                try: v=s.ev(x.expr)
                except Err as e: v=e.e
                if v is EMPTY: v=0.0
            else: v=x.val
            s.memo[c]=v
        return s.memo[c]
    def get(s,e):
        v=s.ev(e)
        if isinstance(v,E): raise Err(v)
        return v
    def ev(s,e):
        k=e[0]
        if k=='lit': return e[1]
        if k=='cell': return s.value(e[1])
        if k=='neg': return -num(s.get(e[1]))
        if k=='bin':
            o=e[1]; a=s.get(e[2]); b=s.get(e[3])
            if o=='&': return fmt(a)+fmt(b)
            if o in('=','<>','<','<=','>','>='): return s.cmp(o,a,b)
            x,y=num(a),num(b)
            if o=='+': return ok(x+y)
            if o=='-': return ok(x-y)
            if o=='*': return ok(x*y)
            if o=='/':
                if y==0: raise Err(E('#DIV/0!'))
                return ok(x/y)
            if x==0 and y<0: raise Err(E('#DIV/0!'))
            try: return ok(x**y)
            except OverflowError: raise Err(E('#VALUE!'))
        f,a=e[1],e[2]
        if f=='IF': return s.get(a[1] if boolean(s.get(a[0])) else a[2])
        if f=='ABS': return abs(num(s.get(a[0])))
        if f=='LEN': return float(len(fmt(s.get(a[0]))))
        if f=='ROUND':
            x=s.get(a[0]); n=s.get(a[1]); x=num(x); n=num(n)
            if n!=int(n) or not 0<=n<=6: raise Err(E('#VALUE!'))
            return float(Decimal(repr(x)).quantize(Decimal(1).scaleb(-int(n)),ROUND_HALF_UP))
        ns=[]
        for x in a:
            if x[0]=='range':
                for c in rng(x[1],x[2]):
                    v=s.value(c)
                    if isinstance(v,E): raise Err(v)
                    if isinstance(v,float): ns.append(v)
            else: ns.append(num(s.get(x)))
        if f=='COUNT': return float(len(ns))
        if f=='SUM': return ok(sum(ns,0.0))
        if f=='AVERAGE':
            if not ns: raise Err(E('#DIV/0!'))
            return ok(sum(ns,0.0)/len(ns))
        return (min if f=='MIN' else max)(ns) if ns else 0.0
    def cmp(s,o,a,b):
        if a is EMPTY and b is EMPTY: a=b=0.0
        z=lambda v: 0.0 if isinstance(v,float) else False if isinstance(v,bool) else ''
        if a is EMPTY: a=z(b)
        if b is EMPTY: b=z(a)
        if type(a)!=type(b):
            if o=='=': return False
            if o=='<>': return True
            raise Err(E('#VALUE!'))
        return {'=':a==b,'<>':a!=b,'<':a<b,'<=':a<=b,'>':a>b,'>=':a>=b}[o]
def main():
    cells={}; hist=[]; sh=None
    def put(n):
        nonlocal cells
        hist.append(cells); cells=n
    for line in sys.stdin.read().split('\n'):
        l=line.strip()
        if not l or l[0]=='#': continue
        bad=lambda: print('error: '+l)
        m=re.fullmatch(r'([A-Za-z]+\d+)\s*=(.*)',l,re.S)
        if m:
            t=m[1].upper()
            if not iscell(t): bad(); continue
            n=dict(cells); raw=m[2].strip()
            if raw=='':
                if cell(t) in cells: n.pop(cell(t)); put(n)
                continue
            n[cell(t)]=Cell(raw); put(n); continue
        w=l.split(); cmd=w[0]; arg=''.join(w[1:]).upper() if len(w)>1 else ''
        if cmd=='undo' and len(w)==1:
            if hist: cells=hist.pop()
            else: print('nothing to undo')
            continue
        if cmd=='insert' and len(w)==2 and re.fullmatch(r'[1-9]\d?',arg):
            N=int(arg); n={}; fail=False
            for c,x in cells.items():
                nc=(c[0]+1,c[1]) if c[0]>=N else c
                if nc[0]>99: fail=True
                y=x
                if x.toks:
                    tk=[]
                    for i,(k,t) in enumerate(x.toks):
                        if k=='name' and iscell(t) and not (i+1<len(x.toks) and x.toks[i+1]==['op','(']):
                            r=cell(t)
                            if r[0]>=N:
                                if r[0]==99: fail=True
                                t=name((r[0]+1,r[1]))
                        tk.append([k,t])
                    if not fail: y=Cell('='+''.join(('"' and t) for _,t in tk))
                n[nc]=y
            if fail: bad()
            else: put(n)
            continue
        if cmd in('print','source','clear','deps') and arg:
            r=re.fullmatch(r'([A-Z]+\d+):([A-Z]+\d+)',arg)
            if cmd=='print' and r and iscell(r[1]) and iscell(r[2]):
                sh=Sheet(cells)
                for c in rng(cell(r[1]),cell(r[2])):
                    if c in cells: print(f'{name(c)}: {fmt(sh.value(c))}')
                continue
            if iscell(arg) and len(w)==2:
                c=cell(arg)
                if cmd=='clear':
                    if c in cells: n=dict(cells); n.pop(c); put(n)
                elif cmd=='print': print(f'{arg}: '+(fmt(Sheet(cells).value(c)) if c in cells else '(empty)'))
                elif cmd=='source': print(f'{arg}: '+(cells[c].src if c in cells else '(empty)'))
                else:
                    sh=Sheet(cells); seen=set(); st=[c]
                    while st:
                        q=st.pop()
                        for d,x in cells.items():
                            if q in x.deps and d not in seen: seen.add(d); st.append(d)
                    print(f'{arg}: '+(' '.join(name(d) for d in sorted(seen,key=lambda d:(d[1],d[0]))) or '(none)'))
                continue
        bad()
main()
