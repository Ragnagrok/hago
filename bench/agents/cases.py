import random,subprocess,sys,os,json
H={}
def c(n,t): H[n]=t
c('numbers','A1 = 12.5\nA2 = -3\nA3 = 1e5\nA4 = .5\nA5 = 007\nprint A1:A5\nsource A3\nsource A5\nB1 = =A5+A1\nprint B1\nB2 = =1/3\nprint B2\nB3 = =2/3\nprint B3\nB4 = =0-0\nprint B4\nB5 = =-0.0000001\nprint B5')
c('texts','A1 = "say ""hi"""\nprint A1\nsource A1\nA2 = hello there  \nprint A2\nsource A2\nA3 = ""\nprint A3\nprint A1:A3\nsource A3\nA4 = say "x"\nsource A4')
c('booleans','A1 = true\nA2 = False\nprint A1:A2\nsource A1\nB1 = =A1+A1\nprint B1\nB2 = =a1=true\nprint B2\nB3 = =TRUE&1\nprint B3\nB4 = =TRUE=1\nprint B4')
c('blank and comments','\n  \n# a\n   # b\nprint A1\nprint A1:B2\nA1=5\nprint   A1')
c('precedence','A1 = =1+2*3\nA2 = =(1+2)*3\nA3 = =2^3^2\nA4 = =-2^2\nA5 = =2^-1\nA6 = =10-3-2\nA7 = =100/10/5\nA8 = =1+1&2+3\nA9 = =1&2=12\nA10 = =--3\nA11 = =2*-3\nA12 = =-2^-2\nA13 = =1&2="12"\nprint A1:A13')
c('not formulas','A1 = =1<2<3\nA2 = =1+\nA3 = =(1\nA4 = =A1:B2\nA5 = =FOO\nA6 = =A0\nA7 = =A100\nA8 = =\nA9 = =1 2\nA10 = =SUM(1,)\nA11 = ="abc\nA12 = =1..2\nA13 = =AB1+1\nprint A1:A13\nsource A2\nsource A9')
c('names and arguments','A1 = =FOO(1)\nA2 = =SUM()\nA3 = =IF(1,2)\nA4 = =ABS(A5:A6)\nA5 = =ABS(1,2)\nA6 = =FOO(ABS())\nA7 = =IF(TRUE,1,FOO())\nA8 = =ABS()+(\nA9 = =LEN()\nprint A1:A9')
c('aggregates','A1 = 1\nA2 = x\nA3 = TRUE\nA5 = 4\nB1 = =SUM(A1:A5)\nB2 = =COUNT(A1:A5)\nB3 = =AVERAGE(A1:A5)\nB4 = =MIN(A1:A5)\nB5 = =MAX(A1:A5,10)\nB6 = =SUM(TRUE,A4,2)\nB7 = =COUNT(TRUE,A4,2)\nB8 = =SUM("a")\nB9 = =AVERAGE(C1:C3)\nB10 = =SUM(C1:C3)\nB11 = =MIN(C1:C3)\nB12 = =MAX(0-5,0-7)\nB13 = =SUM(A5:A1)\nprint B1:B13')
c('if','A1 = =IF(1>2,1/0,5)\nA2 = =IF(1<2,1/0,5)\nA3 = =IF(C1,1,2)\nA4 = =IF("a",1,2)\nA5 = =IF(3,"y","n")\nA6 = =IF(1/0,1,2)\nA7 = =IF(TRUE,C1,2)\nA8 = =IF(0,1,IF(FALSE,2,3))\nprint A1:A8')
c('round','A1 = =ROUND(2.5,0)\nA2 = =ROUND(-2.5,0)\nA3 = =ROUND(0.125,2)\nA4 = =ROUND(1,7)\nA5 = =ROUND(1,0.5)\nA6 = =ROUND(1,-1)\nA7 = =ROUND("a",1)\nA8 = =ROUND(1234.5678,6)\nA9 = =ROUND(-0.4,0)\nA10 = =ROUND(1/0,9)\nprint A1:A10')
c('abs and len','A1 = =ABS(-3)\nA2 = =ABS(TRUE)\nA3 = =LEN("ñandú")\nA4 = =LEN(C1)\nA5 = =LEN(12.50)\nA6 = =LEN(TRUE)\nA7 = =ABS("x")\nA8 = =LEN(1/3)\nprint A1:A8')
c('joining','A1 = =1&"a"&TRUE\nA2 = =C1&C2\nA3 = =C1&1/4\nA4 = ="a""b"&"c"\nprint A1:A4\nsource A4\nB1 = =LEN(A4)\nprint B1')
c('comparing','A1 = ="a"<"b"\nA2 = ="B"<"a"\nA3 = =FALSE<TRUE\nA4 = =1="1"\nA5 = =1<>"1"\nA6 = =1<"1"\nA7 = =C1=0\nA8 = =C1=""\nA9 = =C1=FALSE\nA10 = =C1=C2\nA11 = =C1<C2\nA12 = =C1<"a"\nA13 = =1>=1\nA14 = =C1<>C2\nA15 = =1/0=1/0\nprint A1:A15')
c('dividing','A1 = =1/0\nA2 = =0/0\nA3 = =0^-1\nA4 = =0^0\nA5 = =(-8)^0.5\nA6 = =1/C1\nA7 = =(-2)^3\nA8 = =10^308*10\nA9 = =(-8)^(1/3)\nA10 = =4^0.5\nprint A1:A10')
c('first error','A1 = =1/0+"a"\nA2 = ="a"+1/0\nA3 = =A1&A4\nA4 = =FOO()\nA5 = =A4&A1\nA6 = =SUM(A4:A4,A1)\nB1 = =1/0\nB2 = ="x"*2\nA7 = =SUM(A2:B2)\nA8 = =COUNT(B1:B2)\nprint A1:B8')
c('cycles','A1 = =A1\nA2 = =A3\nA3 = =A2+1\nA4 = =A3\nA5 = =IF(TRUE,1,A5)\nA6 = =SUM(A6:A9)\nB1 = 3\nB2 = =B1\nB3 = =COUNT(A4:B1)\nprint A1:B6\nA3 = 4\nprint A1:B6')
c('cycles and bad formulas','A1 = =A1+FOO()\nprint A1\nA2 = =A3&ABS()\nA3 = =A2\nprint A2:A3\ndeps A2\ndeps A3')
c('deps','A1 = 1\nB1 = =A1\nA2 = =B1+A1\nC3 = =SUM(A1:B2)\nD1 = =IF(TRUE,1,C3)\nZ9 = =D1\nB10 = =A1\nB9 = =A1\ndeps A1\ndeps C3\ndeps Z9\ndeps B2\ndeps Y50')
c('deps in a cycle','A1 = =B1\nB1 = =A1\nC1 = =B1\ndeps A1\ndeps B1\ndeps C1')
c('source','A1 = = sum( a1 : b2 , 1.50 ) + true\nsource A1\nA2 = =( 1 + 2 )* "a  b"&c3\nsource a2\nA3 = 1.50\nsource A3\nA4 = =1 +\nsource A4\nA5 = =foo( 1 )\nsource A5\nA6 = =if(a1<>1,2 , 3)\nsource A6\nsource A7')
c('insert','A1 = 1\nA2 = 2\nA3 = 3\nB1 = =SUM(A1:A3)\nB2 = =A2\nB3 = =A1+A3\ninsert 2\nprint A1:B4\nsource B1\nsource B3\nsource B4\nA2 = 10\nprint B1\ninsert 1\nsource B2\nprint A1:B5\ninsert 50\nsource B2')
c('insert and odd formulas','A5 = =FOO(A5,1)\nA6 = =1+A6+\nA7 = ="A5"&A5\nA8 = A5\nA9 = =SUM(B9:A2)\ninsert 3\nsource A6\nsource A7\nsource A8\nsource A9\nsource A10')
c('insert at the end','A99 = 1\ninsert 5\nprint A99\nclear A99\ninsert 5\nB1 = =A99\ninsert 99\ninsert 100\ninsert 0\nsource B1\nB1 = =FOO(A99)\ninsert 50\nB1 = =A99+\ninsert 50\nundo\nundo\nprint B1')
c('undo','A1 = 1\nA1 = 2\nclear A1\nclear A1\nprint A1\nundo\nprint A1\nundo\nprint A1\nundo\nprint A1\nundo\nA1 = 5\nundo\nprint A1\nundo')
c('undo an insert','A1 = 1\nB5 = =A1\ninsert 1\nA1 = 7\nundo\nprint A1:B6\nundo\nprint A1:B6\nsource B5')
c('undo and what does nothing','A1 = 1\nB1 =\nclear C1\nprint A1\nA0 = 3\nundo\nprint A1\nundo')
c('assigning nothing','A1 = 3\nA1 =\nprint A1\nundo\nprint A1')
c('errors','foo\nprint\nprint A0\nprint AB1\nprint A1:\nprint A1:B\nprint A1 B1\nclear A1:B2\ninsert x\ninsert 1.5\nAB1 = 3\nA00 = 3\nundo 2\nsource\n  deps   A100  ')
c('ranges print','B2 = 1\nA3 = 2\nC1 = =B2&"!"\nprint C3:A1\nprint a1:c1\nprint B2:B2')
c('changing','A1 = 1\nA2 = =A1*2\nA3 = =A2*2\nprint A3\nA1 = 5\nprint A3\nA2 = x\nprint A3\nclear A2\nprint A3')
c('a long chain','A1 = 1\n'+'\n'.join(f'A{i} = =A{i-1}+1' for i in range(2,100))+'\nprint A99\nB1 = =SUM(A1:A99)\nprint B1\n'+'\n'.join(f'{chr(65+j)}{i} = ={chr(65+j-1)}{i}+{chr(65+j)}{i-1}' for j in range(3,12) for i in range(2,40))+'\nprint L39\nC1 = 1\nprint D2')
def rnd(seed):
    R=random.Random(seed); cs=[c+str(r) for c in 'ABC' for r in range(1,7)]
    def e(d):
        k=R.random()
        if d==0 or k<.3: return R.choice([str(R.randint(0,9)),str(R.randint(0,20)/4),R.choice(cs),R.choice(cs),R.choice(cs),R.choice(['TRUE','false','"a"','"b c"'])])
        if k<.75: return e(d-1)+R.choice([' + ','-','*','/','&','=','<','>=','<>'] if R.random()<.5 else ['+','-','*','+'])+e(d-1) if R.random()<.5 else '('+e(d-1)+R.choice(['+','-','*','/','&','=','<','<='])+e(d-1)+')'
        if k<.82: return '-'+e(d-1)
        if k<.92: return R.choice(['SUM','min','MAX','COUNT','AVERAGE'])+'('+','.join(R.choice([R.choice(cs)+':'+R.choice(cs),e(d-1)]) for _ in range(R.randint(1,2)))+')'
        return 'IF('+e(d-1)+','+e(d-1)+','+e(d-1)+')'
    out=[]
    for _ in range(45):
        k=R.random(); x=R.choice(cs)
        if k<.2: out.append(f'{x} = {R.choice([R.randint(-9,9),R.randint(-40,40)/4,"word","TRUE"])}')
        elif k<.62: out.append(f'{x} = ={e(R.randint(1,3))}')
        elif k<.68: out.append('clear '+x)
        elif k<.74: out.append(f'insert {R.randint(1,7)}')
        elif k<.82: out.append('undo')
        elif k<.88: out.append('deps '+x)
        elif k<.93: out.append('source '+x)
        else: out.append('print A1:C9')
    return '\n'.join(out+['print A1:C20'])
for i in range(30): H[f'random {i}']=rnd(i)
ref=os.path.join(os.path.dirname(__file__),'ref.py'); d=sys.argv[1]; bad=[]
for n,t in H.items():
    want=subprocess.run(['python3',ref],input=t+'\n',capture_output=True,text=True).stdout
    try: p=subprocess.run(['./run'],cwd=d,input=t+'\n',capture_output=True,text=True,timeout=20); got=p.stdout
    except Exception as x: got=repr(x); p=None
    if got.rstrip('\n')!=want.rstrip('\n'):
        a,b=want.split('\n'),got.split('\n'); i=next((i for i,(x,y) in enumerate(zip(a,b)) if x!=y),min(len(a),len(b)))
        bad.append(n); print('FAIL',n,'| want',repr(a[i] if i<len(a) else ''),'| got',repr(b[i] if i<len(b) else ''), (p.stderr[:120] if p else ''))
hand=[b for b in bad if not b.startswith('random')]
print(json.dumps({'ok':len(H)-len(bad),'of':len(H),'hand_failed':len(hand)}))
