# python3 judge.py DIR STAGE [SHOW]: runs DIR/run with scripts that its author has
# not seen, and says how many of its answers are those of ref.py
import json, random, subprocess, sys
from ref import run

H = {}
def c(stage, name, text): H[name] = (stage, text)
SHOP = 'product APPLE "Red apple" 1.50\nproduct PEN Pen 2.00\nproduct T-SHIRT2 "T shirt" 12.99\nreceive APPLE 10\nreceive PEN 3\n'
c(1, 'lines and forms', '\n   \n# a\n  # b "\nfoo\nproduct\nproduct apple A 1.00\nproduct A1- "" 1.00\nproduct A1- "x y" 1.00\nproduct B "x"y 1.00\nproduct B x"y 1.00\nproduct B "x y 1.00\nproduct "B" x 1.00\nproduct B x 0.00\nproduct B x 01.00\nproduct B x 1.0\nproduct B x .50\nproduct B x 12345678.00\nproduct B   x    0.05   \nStock\nstock\nstock 1\n"stock"\nproduct 1A x 1.00\nproduct B x 1.00 2')
c(1, 'quantities', SHOP + 'receive APPLE 0\nreceive APPLE 01\nreceive APPLE 1234567\nreceive APPLE 999999\nreceive APPLE -1\nreceive NO 1\nreceive NO x\nstock')
c(1, 'an order', SHOP + 'order "Ana Paz"\nadd 1 PEN 1\nadd 1 APPLE 2\nadd 1 PEN 1\nshow 1\nplace 1\nshow 1\nstock\nship 1\nstock\nshow 1\norders')
c(1, 'errors of an order', SHOP + 'order Bo\nadd 2 APPLE 1\nadd 2 NO 1\nadd 1 NO 1\nadd 1 APPLE 1\nplace 2\nplace 1\nadd 1 NO 1\nadd 1 APPLE 1\nremove 1 APPLE\nremove 1 NO\nship 1\nship 1\ncancel 1\nplace 1\norder Bo\nplace 2\nship 2\nremove 2 APPLE\ncancel 2\ncancel 2\nship 2\nadd 2 APPLE 1\nshow 3\norder\norder a b')
c(1, 'not enough', SHOP + 'order Bo\nadd 1 PEN 4\nadd 1 APPLE 11\nplace 1\nremove 1 PEN\nplace 1\nreceive APPLE 1\nplace 1\nstock\norder Bo\nadd 2 APPLE 1\nplace 2\ncancel 1\nplace 2\nstock')
c(1, 'prices of then', SHOP + 'order Bo\nadd 1 PEN 1\norder Bo\nadd 2 PEN 2\norder Al\nadd 3 PEN 3\nplace 1\ncancel 2\nproduct PEN "Red pen" 3.00\nshow 1\nshow 2\nshow 3\nplace 3\nshow 3\norders\norders placed\norders cancelled\norders draft\norders shipped\norders foo\norders placed now')
c(1, 'removing and adding', SHOP + 'order Bo\nadd 1 PEN 1\nadd 1 APPLE 1\nremove 1 PEN\nadd 1 PEN 1\nshow 1\nremove 1 PEN\nremove 1 PEN\nremove 1 APPLE\nshow 1\nplace 1')
TAX = 'product APPLE "Red apple" 1.50 10%\nproduct PEN Pen 2.00 21%\nproduct MUG Mug 3.33 10%\nproduct BOOK Book 9.99\nreceive APPLE 100\nreceive PEN 100\nreceive MUG 100\nreceive BOOK 100\n'
c(2, 'taxes', TAX + 'order Bo\nadd 1 PEN 3\nadd 1 APPLE 1\nadd 1 MUG 1\nadd 1 BOOK 2\nshow 1\nproduct PEN Pen 2.00\nshow 1\nplace 1\nproduct PEN Pen 2.00 100%\nshow 1\norders\nproduct A A 1.00 101%\nproduct A A 1.00 01%\nproduct A A 1.00 0%\nproduct A A 1.00 5% 5\nproduct A A 1.00 5\nproduct A A 1.00 %\norder Bo\nadd 2 A 1\nshow 2')
c(2, 'bulk', TAX + 'bulk APPLE 10 1.25\nbulk APPLE 50 1.00\nbulk NO 5 1.00\nbulk APPLE 5\nbulk APPLE 5 0.00\norder Bo\nadd 1 APPLE 9\nshow 1\nadd 1 APPLE 1\nshow 1\nadd 1 APPLE 60\nshow 1\nbulk APPLE 50 1.75\nshow 1\nproduct APPLE Apple 5.00\nshow 1\nplace 1\nbulk APPLE 50 0.01\nshow 1')
c(2, 'codes', TAX + 'code TEN 10%\ncode FIVE 5.00\ncode PENS 50% PEN NO\ncode PENS 50% PEN\ncode TWO 4.00 BOOK PEN\norder Bo\nadd 1 PEN 1\nadd 1 APPLE 1\nadd 1 BOOK 1\nuse 1 NO\nuse 2 NO\nuse 2 TEN\nuse 1 TEN\nshow 1\nuse 1 FIVE\nshow 1\nuse 1 PENS\nshow 1\nuse 1 TWO\nshow 1\ncode TWO 100%\nshow 1\nplace 1\ncode TWO 1%\nshow 1\nuse 1 TEN\nuse 1 NO\nuse 1 none\norder Bo\nuse 2 TEN\nshow 2\nuse 2 none\nshow 2\nuse 2 "none"\nuse 2 ten\ncode X 0%\ncode X 0.00\ncode X 1\ncode X\norders')
c(2, 'half cents', 'product A A 0.05 10%\nproduct B B 0.15 10%\nproduct C C 0.25 50%\ncode H 50%\norder x\nadd 1 A 1\nadd 1 B 1\nadd 1 C 1\nshow 1\nuse 1 H\nshow 1')
W = TAX + 'warehouse SOUTH\nwarehouse NORTH\nreceive APPLE 5 SOUTH\nreceive PEN 200 SOUTH\nreceive PEN 50 NORTH\n'
c(3, 'warehouses', W + 'stock\nwarehouse SOUTH\nwarehouse MAIN\nwarehouse south\nreceive PEN 1 WEST\nreceive NO 1 WEST\nmove PEN 10 SOUTH NORTH\nmove PEN 10 WEST EAST\nmove PEN 10 MAIN EAST\nmove NO 10 WEST EAST\nmove PEN 1000 MAIN SOUTH\nmove PEN 100 MAIN SOUTH\nmove PEN 5 NORTH NORTH\nstock\nreceive MUG 1\nmove MUG 1 MAIN')
c(3, 'reserving', W + 'order Bo\nadd 1 PEN 150\nadd 1 APPLE 103\nplace 1\nstock\norder Bo\nadd 2 PEN 130\nplace 2\nstock\norder Bo\nadd 3 PEN 60\nplace 3\nstock\norder Bo\nadd 4 PEN 11\nplace 4\nmove PEN 100 MAIN NORTH\nmove PEN 10 MAIN NORTH\nstock')
c(3, 'parcels', W + 'order Bo\nadd 1 APPLE 103\nadd 1 PEN 150\nadd 1 MUG 1\nship 1\nplace 1\nship 1 WEST\nship 1 NORTH\nship 1 SOUTH\nshow 1\nstock\nship 1 SOUTH\norders sending\norders\nship 1\nshow 1\nship 1\nship 1 MAIN\nstock\nship 2 WEST')
c(3, 'cancelling a part', W + 'bulk PEN 100 1.00\ncode FIVE 5.00\norder Bo\nadd 1 PEN 340\nadd 1 APPLE 103\nadd 1 MUG 1\nuse 1 FIVE\nplace 1\nship 1 SOUTH\nshow 1\nbulk PEN 10 0.10\ncancel 1\nshow 1\nstock\ncancel 1\norders')
R = TAX + 'code TEN 10%\norder Ana\nadd 1 PEN 7\nadd 1 MUG 3\nadd 1 APPLE 4\nuse 1 TEN\n'
c(4, 'tax by line', 'product A A 0.05 10%\nproduct B B 0.15 10%\nproduct C C 1.04 10%\norder x\nadd 1 A 1\nadd 1 B 1\nadd 1 C 1\nshow 1')
c(4, 'returns', R + 'return 1 PEN 1\nplace 1\nreturn 1 PEN 1\nship 1\nreturn 1 PEN 1 WEST\nreturn 2 PEN 1 WEST\nreturn 1 BOOK 1\nreturn 1 NO 1\nreturn 1 PEN 8\nreturn 1 PEN 2\nreturn 1 MUG 1\nreturn 1 PEN 1\nreturn 1 MUG 1\nshow 1\nreturn 1 PEN 5\nreturn 1 PEN 4\nreturn 1 MUG 1\nshow 1\nstock\nbalance Ana\norders')
c(4, 'returns of a part', R + 'warehouse SOUTH\nreceive PEN 120 SOUTH\nadd 1 PEN 203\nplace 1\nship 1 SOUTH\nreturn 1 MUG 1\nreturn 1 PEN 200\nreturn 1 PEN 3 SOUTH\ncancel 1\nshow 1\nstock\nship 1\nreturn 1 PEN 150 SOUTH\nshow 1')
c(4, 'accounts', R + 'balance Ana\nbalance Bo\npay Bo 1.00\nlimit Bo 1.00\ncustomers\nplace 1\nbalance Ana\npay Ana 10.00\nbalance Ana\npay Ana 0.00\npay Ana 100.00\nbalance Ana\norder "Al Z"\ncustomers\nadd 2 BOOK 1\nplace 2\ncustomers\ncancel 2\ncancel 1\ncustomers\npay "Al Z" 0.01\ncustomers\nbalance\ncustomers x')
c(4, 'limits', R + 'limit Ana 10.00\nplace 1\norder Ana\nadd 2 BOOK 1\nplace 2\nlimit Ana none\nplace 1\nlimit Ana 0.00\nplace 2\nshow 1\npay Ana 50.00\nplace 2\nshow 2\norder Ana\nadd 3 BOOK 1000\nplace 3\nlimit Ana\nlimit Ana "none"')
K = 'product APPLE "Red apple" 1.50 10% kg\nproduct PLUM Plum 0.99 kg\nproduct PEN Pen 2.00 21%\nwarehouse SOUTH\n'
c(5, 'by the kilo', K + 'receive APPLE 2.5\nreceive PEN 2.5\nreceive PEN 2.0\nreceive APPLE 0.125 SOUTH\nreceive APPLE 00.5\nreceive APPLE .5\nreceive APPLE 1.\nreceive APPLE 1.2345\nreceive APPLE 0\nreceive APPLE 0.000\nreceive PEN 0.5 WEST\nreceive NO 0.5\nstock\nproduct APPLE A 1.00\nproduct PEN A 1.00 5% kg\nproduct PEN A 1.00 kg 5%\nproduct PLUM Plums 1.00 5% kg\nbulk APPLE 1.5 1.25\nbulk PEN 1.5 1.00\norder Bo\nadd 1 APPLE 1.25\nadd 1 PEN 1.5\nadd 2 PEN 1.5\nadd 1 PLUM 0.335\nshow 1\nadd 1 APPLE 0.25\nshow 1\nplace 1\nadd 1 PEN 1.5\nadd 1 PEN 1')
c(5, 'kilos that leave and come back', K + 'receive APPLE 2.5\nreceive APPLE 2 SOUTH\nreceive PEN 9\norder Bo\nadd 1 APPLE 3.75\nadd 1 PEN 1\nplace 1\nstock\nship 1 SOUTH\nship 1\nreturn 1 APPLE 0.333\nreturn 1 PEN 0.5\nreturn 1 PLUM 0.5\nreturn 1 APPLE 3.418\nreturn 1 APPLE 3.417 SOUTH\nshow 1\nstock\nmove APPLE 0.4 MAIN SOUTH\nmove APPLE 0.333 MAIN SOUTH\nmove PEN 0.5 MAIN SOUTH\nmove PEN 0.5 MAIN WEST\nstock\nbalance Bo')
c(5, 'waiting', K + 'receive PEN 3\norder Ana\nadd 1 PEN 2\nadd 1 APPLE 2\nplace 1\norder Bo\nadd 2 PEN 4\nplace 2\norder Cy\nadd 3 APPLE 0.5\nplace 3\norders waiting\nbalance Ana\nproduct APPLE Apple 9.00 10% kg\nship 1\nplace 1\nadd 1 PEN 1\nstock\nreceive APPLE 1\nreceive APPLE 1\nstock\nreceive APPLE 0.5\nshow 1\nshow 3\nship 1\nreturn 1 PEN 1\nreceive PEN 1\nreturn 1 PEN 1\norders')
c(5, 'waiting for what is cancelled', K + 'receive PEN 10\norder Ana\nadd 1 PEN 8\nplace 1\norder Bo\nadd 2 PEN 5\nplace 2\norder Cy\nadd 3 PEN 2\nadd 3 PLUM 1\nplace 3\norder Di\nadd 4 PEN 9\nplace 4\nlimit Di 1.00\norder Di\nadd 5 PEN 99\nplace 5\nreceive PLUM 1\ncancel 3\ncancel 1\ncancel 4\nstock\norders\nreceive PEN 20\ncustomers\ncancel 2\nreceive PEN 10')

def rnd(stage, seed):
    R = random.Random(seed * 10 + stage)
    P = ['APPLE', 'PEN', 'MUG', 'A-1']
    C = ['Ana', '"Bo Li"', 'Cy']
    W = ['MAIN', 'SOUTH', 'NORTH']
    kg = {p: stage >= 5 and R.random() < .5 for p in P}
    out = []
    n = 0
    amt = lambda top: f'{R.randint(0, top)}.{R.randint(1, 99):02d}'
    qty = lambda p, top: (f'{R.randint(0, top)}.{R.randint(1, 999)}' if R.random() < .6 else str(R.randint(1, top))) if kg[p] and R.random() < .95 or stage >= 5 and R.random() < .03 else str(R.randint(1, top))
    tax = lambda: f' {R.choice([0, 5, 10, 10, 21, 33])}%' if stage >= 2 and R.random() < .8 else ''
    prod = lambda p: f'product {p} {R.choice([p.lower(), chr(34) + p.lower() + " big" + chr(34)])} {amt(12)}{tax()}' + (' kg' if kg[p] and R.random() < .97 else '')
    o = lambda: str(R.randint(max(1, n - 4), n + (R.random() < .05))) if n else '1'
    for p in P:
        if R.random() < .95: out.append(prod(p))
    if stage >= 3: out += [f'warehouse {w}' for w in W[1:] if R.random() < .9]
    def w(): return ' ' + R.choice(W) if stage >= 3 and R.random() < .6 else ''
    for p in P: out.append(f'receive {p} {qty(p, 20)}{w()}')
    acts = [(6, 'add'), (4, 'place'), (3, 'ship'), (1.2, 'cancel'), (3, 'show'), (1.5, 'stock'), (1.2, 'orders'), (2.5, 'receive'), (2.5, 'order'), (.5, 'remove'), (.7, 'product')]
    if stage >= 2: acts += [(.8, 'bulk'), (.9, 'code'), (1.5, 'use')]
    if stage >= 3: acts += [(1.2, 'move')]
    if stage >= 4: acts += [(3, 'return'), (.8, 'pay'), (.8, 'customers'), (.4, 'limit'), (.5, 'balance')]
    for _ in range(90):
        a = R.choices([x for _, x in acts], [x for x, _ in acts])[0]; p = R.choice(P)
        if a == 'order': n += 1; out.append(f'order {R.choice(C)}'); out += [f'add {n} {(q := R.choice(P))} {qty(q, 9)}' for _ in range(R.randint(1, 3))]
        elif a == 'add': out.append(f'add {o()} {p} {qty(p, 9)}')
        elif a in ('place', 'cancel', 'show'): out.append(f'{a} {o()}')
        elif a == 'ship': out.append(f'ship {o()}{w()}')
        elif a == 'remove': out.append(f'remove {o()} {p}')
        elif a == 'receive': out.append(f'receive {p} {qty(p, 15)}{w()}')
        elif a == 'product': out.append(prod(p))
        elif a == 'bulk': out.append(f'bulk {p} {qty(p, 12)} {amt(8)}')
        elif a == 'code': out.append(f"code {R.choice(['X', 'Y'])} {R.choice([str(R.randint(1, 100)) + '%', amt(20)])}" + ''.join(' ' + q for q in R.sample(P, R.choice([0, 0, 1, 2]))))
        elif a == 'use': out.append(f"use {o()} {R.choice(['X', 'Y', 'X', 'Y', 'none'])}")
        elif a == 'move': out.append(f'move {p} {qty(p, 9)} {R.choice(W)} {R.choice(W)}')
        elif a == 'return': out.append(f'return {o()} {p} {qty(p, 4)}{w()}')
        elif a == 'pay': out.append(f'pay {R.choice(C)} {amt(60)}')
        elif a == 'limit': out.append(f"limit {R.choice(C)} {R.choice(['none', amt(150)])}")
        elif a == 'balance': out.append(f'balance {R.choice(C)}')
        else: out.append(a)
    return '\n'.join(out + ['stock', 'orders'] + [f'show {i}' for i in range(1, n + 1)] + (['customers'] if stage >= 4 else []))

def cases(stage):
    return [(n, t) for n, (s, t) in H.items() if s <= stage] + [(f'random {i}', rnd(stage, i)) for i in range(40)]

if __name__ == '__main__':
    d, stage, ok, bad = sys.argv[1], int(sys.argv[2]), 0, []
    cs = cases(stage)
    for name, text in cs:
        want = run(stage, text)
        try:
            got = subprocess.run(['./run'], cwd=d, input=text + '\n', capture_output=True, text=True, timeout=20)
            got = got.stdout.split('\n') if got.returncode == 0 else [f'status {got.returncode}: {got.stderr[:200]}']
        except Exception as e: got = [str(e)[:200]]
        while got and got[-1] == '': got.pop()
        if got == want: ok += 1; continue
        i = next((i for i, (x, y) in enumerate(zip(want, got)) if x != y), min(len(want), len(got)))
        bad.append((name, want[i:i + 1], got[i:i + 1]))
    for b in bad[:int(sys.argv[3]) if len(sys.argv) > 3 else 6]: print('FAIL', *b)
    print(json.dumps({'ok': ok, 'of': len(cs), 'by hand failed': len([b for b in bad if not b[0].startswith('random')])}))
