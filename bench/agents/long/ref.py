# The shop of SPEC-1.md to SPEC-5.md, at each of its five stages: what judge.py
# compares with.   python3 ref.py STAGE < commands
import re, sys

def rhu(n, d):  # n / d rounded, a half away from zero; n >= 0
    return (2 * n + d) // (2 * d)

def money(c):
    return f'{c // 100}.{c % 100:02d}'

SKU = re.compile(r'[A-Z][A-Z0-9-]*\Z')
NUM = re.compile(r'[1-9][0-9]{0,5}\Z')
QTY = re.compile(r'(0|[1-9][0-9]{0,5})(\.[0-9]{1,3})?\Z')
AMT = re.compile(r'(0|[1-9][0-9]{0,6})\.[0-9][0-9]\Z')
PCT = re.compile(r'(0|[1-9][0-9]{0,2})%\Z')

class Bad(Exception): pass
class Err(Exception): pass

def words(line):
    out, i = [], 0
    while i < len(line):
        if line[i] == ' ': i += 1; continue
        if line[i] == '"':
            j = line.find('"', i + 1)
            if j < 0 or j == i + 1 or (j + 1 < len(line) and line[j + 1] != ' '): raise Bad
            out.append((True, line[i + 1:j])); i = j + 1
        else:
            j = i
            while j < len(line) and line[j] != ' ': j += 1
            w = line[i:j]
            if '"' in w: raise Bad
            out.append((False, w)); i = j
    return out

class Shop:
    def __init__(self, stage):
        self.s = stage
        self.products, self.bulks, self.codes = {}, {}, {}
        self.whs = ['MAIN']
        self.hand = {}      # (sku, warehouse) -> quantity
        self.held = {}      # (sku, warehouse) -> reserved
        self.orders, self.known, self.paid, self.limits = {}, [], {}, {}
        self.queue = []
        self.out = []

    # forms
    def sku(self, w):
        if w[0] or not SKU.match(w[1]): raise Bad
        return w[1]
    def num(self, w):
        if w[0] or not NUM.match(w[1]): raise Bad
        return int(w[1])
    def qty(self, w):  # in thousandths
        if self.s < 5: return self.num(w) * 1000
        if w[0] or not QTY.match(w[1]): raise Bad
        a, _, b = w[1].partition('.')
        q = int(a) * 1000 + int((b + '000')[:3])
        if q == 0: raise Bad
        return q
    def amt(self, w, zero=False):
        if w[0] or not AMT.match(w[1]): raise Bad
        c = int(w[1].replace('.', ''))
        if c == 0 and not zero: raise Bad
        return c
    def pct(self, w):
        if w[0] or not PCT.match(w[1]) or int(w[1][:-1]) > 100: raise Bad
        return int(w[1][:-1])

    # what there must be
    def product(self, k):
        if k not in self.products: raise Err(f'no product {k}')
        return self.products[k]
    def order(self, n):
        if n not in self.orders: raise Err(f'no order {n}')
        return self.orders[n]
    def wh(self, w):
        if w not in self.whs: raise Err(f'no warehouse {w}')
    def state(self, n, *ok):
        if self.orders[n]['state'] not in ok: raise Err(f"order {n} is {self.orders[n]['state']}")
    def customer(self, c):
        if c not in self.known: raise Err(f'no customer {c}')
    def unit(self, k, q):
        if self.products[k]['unit'] != 'kg' and q % 1000: raise Err(f'{k} is sold by the unit')

    def free(self, k, w): return self.hand.get((k, w), 0) - self.held.get((k, w), 0)

    def q(self, k, q, unit=None):  # a quantity as it is written
        kg = (unit or self.products[k]['unit']) == 'kg'
        a, b = divmod(q, 1000)
        t = str(a) + ('.' + f'{b:03d}'.rstrip('0') if b else '')
        return t + (' kg' if kg else '')

    # prices
    def today(self, o):  # each line with today's name, price, tax, unit; and the code
        ls = []
        for k, q in o['lines'].items():
            p = self.products[k]
            price = p['price']
            fit = [m for m in self.bulks.get(k, {}) if m <= q]
            if fit: price = self.bulks[k][max(fit)]
            ls.append(dict(sku=k, q=q, name=p['name'], price=price, tax=p['tax'], unit=p['unit']))
        return ls, (o['code'], self.codes[o['code']]) if o['code'] else None
    def lines(self, o):
        return o['frozen'] if o['frozen'] is not None else self.today(o)
    def sums(self, o):
        ls, code = self.lines(o)
        left = code[1]['off'] if code and code[1]['kind'] == 'amount' else 0
        off = 0
        for l in ls:
            l['amount'] = rhu(l['q'] * l['price'], 1000)
            d = 0
            if code and (not code[1]['skus'] or l['sku'] in code[1]['skus']):
                if code[1]['kind'] == 'percent': d = rhu(l['amount'] * code[1]['off'], 100)
                else: d = min(left, l['amount']); left -= d
            l['net'] = l['amount'] - d; off += d
        net = sum(l['net'] for l in ls)
        rates = sorted({l['tax'] for l in ls if l['tax']})
        if self.s >= 4:
            for l in ls: l['t'] = rhu(l['net'] * l['tax'], 100)
            taxes = [(r, sum(l['t'] for l in ls if l['tax'] == r)) for r in rates]
        else:
            taxes = [(r, rhu(sum(l['net'] for l in ls if l['tax'] == r) * r, 100)) for r in rates]
        return ls, code, off, net, taxes, net + sum(t for _, t in taxes)
    def total(self, o): return self.sums(o)[-1]

    def line(self, text):
        if text.strip(' ') == '' or text.lstrip(' ').startswith('#'): return
        try:
            ws = words(text)
            if ws[0][0]: raise Bad
            f = getattr(self, 'c_' + ws[0][1], None)
            if f is None or ws[0][1] not in COMMANDS or COMMANDS[ws[0][1]] > self.s: raise Bad
            f(ws[1:])
        except Bad: self.out.append('error: bad command')
        except Err as e: self.out.append(f'error: {e}')

    def c_product(self, a):
        if len(a) < 3: raise Bad
        k, name, price = self.sku(a[0]), a[1][1], self.amt(a[2])
        rest, tax, unit = a[3:], 0, 'unit'
        if self.s >= 2 and rest and not rest[0][0] and rest[0][1].endswith('%'): tax = self.pct(rest[0]); rest = rest[1:]
        if self.s >= 5 and rest == [(False, 'kg')]: unit = 'kg'; rest = []
        if rest: raise Bad
        old = self.products.get(k)
        if old and old['unit'] != unit: raise Err(f"{k} is sold by the {'kilo' if old['unit'] == 'kg' else 'unit'}")
        self.products[k] = dict(name=name, price=price, tax=tax, unit=unit)
    def c_receive(self, a):
        if len(a) not in ((2, 3) if self.s >= 3 else (2,)): raise Bad
        k, q = self.sku(a[0]), self.qty(a[1])
        w = self.sku(a[2]) if len(a) == 3 else 'MAIN'
        self.product(k); self.wh(w); self.unit(k, q)
        self.hand[k, w] = self.hand.get((k, w), 0) + q
        self.serve()
    def c_order(self, a):
        if len(a) != 1: raise Bad
        n = len(self.orders) + 1
        self.orders[n] = dict(who=a[0][1], state='draft', lines={}, code=None, frozen=None, held={}, parcels=[], back={}, refund={})
        if a[0][1] not in self.known: self.known.append(a[0][1])
        self.out.append(f'order {n}')
    def c_add(self, a):
        if len(a) != 3: raise Bad
        n, k, q = self.num(a[0]), self.sku(a[1]), self.qty(a[2])
        o = self.order(n); self.product(k); self.unit(k, q); self.state(n, 'draft')
        o['lines'][k] = o['lines'].get(k, 0) + q
    def c_remove(self, a):
        if len(a) != 2: raise Bad
        n, k = self.num(a[0]), self.sku(a[1])
        o = self.order(n); self.state(n, 'draft')
        if k not in o['lines']: raise Err(f'order {n} has no {k}')
        del o['lines'][k]
    def lacks(self, o):
        for k, q in o['lines'].items():
            if sum(self.free(k, w) for w in self.whs) < q: return k
    def reserve(self, o):
        for k, q in o['lines'].items():
            one = [w for w in self.whs if self.free(k, w) >= q]
            for w in one[:1] or self.whs:
                t = min(q, self.free(k, w))
                if t > 0:
                    self.held[k, w] = self.held.get((k, w), 0) + t
                    o['held'][k, w] = t; q -= t
        o['state'] = 'placed'
    def c_place(self, a):
        if len(a) != 1: raise Bad
        n = self.num(a[0]); o = self.order(n); self.state(n, 'draft')
        if not o['lines']: raise Err(f'order {n} is empty')
        k = self.lacks(o)
        if k and self.s < 5: raise Err(f'not enough {k}')
        if self.s >= 4 and o['who'] in self.limits:
            owes = self.owes(o['who']) + self.total(o)
            if owes > self.limits[o['who']]: raise Err(f"{o['who']} would owe {money(owes)}, over {money(self.limits[o['who']])}")
        o['frozen'] = self.today(o)
        if k:
            o['state'] = 'waiting'; self.queue.append(n)
            self.out.append(f'order {n} waits for {k}')
        else: self.reserve(o)
    def serve(self):
        if self.s < 5: return
        for n in list(self.queue):
            o = self.orders[n]
            if not self.lacks(o):
                self.queue.remove(n); self.reserve(o); self.out.append(f'order {n} placed')
    def release(self, o):
        for (k, w), t in o['held'].items(): self.held[k, w] -= t
        o['held'] = {}
    def c_cancel(self, a):
        if len(a) != 1: raise Bad
        n = self.num(a[0]); o = self.order(n)
        self.state(n, 'draft', 'placed', *(['sending'] if self.s >= 3 else []), *(['waiting'] if self.s >= 5 else []))
        if o['back']: raise Err(f'order {n} has returns')
        if o['state'] == 'draft': o['frozen'] = self.today(o)
        self.release(o)
        if o['state'] == 'sending':
            sent = self.sent(o)
            ls, code = o['frozen']
            o['frozen'] = ([dict(l, q=sent[l['sku']]) for l in ls if sent.get(l['sku'])], code)
            o['state'] = 'shipped'
        else: o['state'] = 'cancelled'
        if n in self.queue: self.queue.remove(n)
        self.serve()
    def sent(self, o):
        s = {}
        for _, w, items in o['parcels']:
            for k, q in items: s[k] = s.get(k, 0) + q
        return s
    def parcel(self, o, p):
        unit = {l['sku']: l['unit'] for l in o['frozen'][0]}
        return f'parcel {p[0]} from {p[1]}: ' + ', '.join(f'{self.q(k, q, unit.get(k))} {k}' for k, q in p[2])
    def c_ship(self, a):
        if len(a) not in ((1, 2) if self.s >= 3 else (1,)): raise Bad
        n = self.num(a[0]); w = self.sku(a[1]) if len(a) == 2 else None
        o = self.order(n)
        if w: self.wh(w)
        self.state(n, 'placed', 'sending')
        for x in ([w] if w else self.whs):
            items = [(l['sku'], o['held'][l['sku'], x]) for l in o['frozen'][0] if (l['sku'], x) in o['held']]
            if not items:
                if w: raise Err(f'order {n} has nothing in {w}')
                continue
            for k, q in items:
                self.hand[k, x] -= q; self.held[k, x] -= q; del o['held'][k, x]
            p = (len(o['parcels']) + 1, x, items)
            o['parcels'].append(p)
            if self.s >= 3: self.out.append(self.parcel(o, p))
        o['state'] = 'sending' if o['held'] else 'shipped'
    def c_show(self, a):
        if len(a) != 1: raise Bad
        n = self.num(a[0]); o = self.order(n)
        ls, code, off, net, taxes, total = self.sums(o)
        self.out.append(f"order {n} {o['who']}: {o['state']}")
        for l in ls: self.out.append(f"  {self.q(l['sku'], l['q'], l['unit'])} x {l['sku']} {l['name']} {money(l['price'])} = {money(l['amount'])}")
        if code: self.out.append(f'code {code[0]} -{money(off)}')
        if code or taxes: self.out.append(f'net {money(net)}')
        for r, t in taxes: self.out.append(f'tax {r}% {money(t)}')
        self.out.append(f'total {money(total)}')
        if self.s >= 3:
            for p in o['parcels']: self.out.append(self.parcel(o, p))
        for l in ls:
            if l['sku'] in o['back']: self.out.append(f"returned {self.q(l['sku'], o['back'][l['sku']], l['unit'])} {l['sku']} {money(o['refund'][l['sku']])}")
    def c_stock(self, a):
        if a: raise Bad
        for k in sorted(self.products):
            def t(h, r): return self.q(k, h) + (f' ({self.q(k, r)} reserved)' if r else '')
            self.out.append(f'{k} ' + t(sum(self.hand.get((k, w), 0) for w in self.whs), sum(self.held.get((k, w), 0) for w in self.whs)))
            if len(self.whs) > 1:
                for w in self.whs:
                    if self.hand.get((k, w)): self.out.append(f'  {w} ' + t(self.hand[k, w], self.held.get((k, w), 0)))
    def c_orders(self, a):
        states = ['draft', 'placed', 'shipped', 'cancelled'] + (['sending'] if self.s >= 3 else []) + (['waiting'] if self.s >= 5 else [])
        if len(a) > 1 or a and (a[0][0] or a[0][1] not in states): raise Bad
        for n, o in self.orders.items():
            if not a or o['state'] == a[0][1]: self.out.append(f"{n} {o['who']} {o['state']} {money(self.total(o))}")
    # stage 2
    def c_bulk(self, a):
        if len(a) != 3: raise Bad
        k, q, p = self.sku(a[0]), self.qty(a[1]), self.amt(a[2])
        self.product(k); self.unit(k, q)
        self.bulks.setdefault(k, {})[q] = p
    def c_code(self, a):
        if len(a) < 2: raise Bad
        c = self.sku(a[0])
        if a[1][1].endswith('%'):
            d = dict(kind='percent', off=self.pct(a[1]))
            if d['off'] == 0: raise Bad
        else: d = dict(kind='amount', off=self.amt(a[1]))
        d['skus'] = [self.sku(w) for w in a[2:]]
        for k in d['skus']: self.product(k)
        self.codes[c] = d
    def c_use(self, a):
        if len(a) != 2: raise Bad
        n = self.num(a[0]); c = None if a[1] == (False, 'none') else self.sku(a[1])
        o = self.order(n)
        if c and c not in self.codes: raise Err(f'no code {c}')
        self.state(n, 'draft'); o['code'] = c
    # stage 3
    def c_warehouse(self, a):
        if len(a) != 1: raise Bad
        w = self.sku(a[0])
        if w in self.whs: raise Err(f'warehouse {w} exists')
        self.whs.append(w)
    def c_move(self, a):
        if len(a) != 4: raise Bad
        k, q, x, y = self.sku(a[0]), self.qty(a[1]), self.sku(a[2]), self.sku(a[3])
        self.product(k); self.wh(x); self.wh(y); self.unit(k, q)
        if self.free(k, x) < q: raise Err(f'not enough {k} in {x}')
        self.hand[k, x] -= q; self.hand[k, y] = self.hand.get((k, y), 0) + q
    # stage 4
    def c_return(self, a):
        if len(a) not in (3, 4): raise Bad
        n, k, q = self.num(a[0]), self.sku(a[1]), self.qty(a[2])
        w = self.sku(a[3]) if len(a) == 4 else 'MAIN'
        o = self.order(n); self.wh(w); self.state(n, 'sending', 'shipped')
        ls = [l for l in self.sums(o)[0] if l['sku'] == k]
        if not ls: raise Err(f'order {n} has no {k}')
        self.unit(k, q)
        l, was = ls[0], o['back'].get(k, 0)
        if was + q > self.sent(o).get(k, 0): raise Err(f'not enough {k} was sent')
        f = lambda x: rhu((l['net'] + l['t']) * x, l['q'])
        r = f(was + q) - f(was)
        o['back'][k] = was + q; o['refund'][k] = o['refund'].get(k, 0) + r
        self.hand[k, w] = self.hand.get((k, w), 0) + q
        self.out.append(f'refund {money(r)}')
        self.serve()
    def owes(self, c):
        return sum(self.total(o) - sum(o['refund'].values()) for o in self.orders.values() if o['who'] == c and o['state'] in ('placed', 'sending', 'shipped', 'waiting')) - self.paid.get(c, 0)
    def says(self, c):
        x = self.owes(c)
        self.out.append(f'{c} owes nothing' if x == 0 else f'{c} owes {money(x)}' if x > 0 else f'{c} is owed {money(-x)}')
    def c_pay(self, a):
        if len(a) != 2: raise Bad
        m = self.amt(a[1]); self.customer(a[0][1])
        self.paid[a[0][1]] = self.paid.get(a[0][1], 0) + m
    def c_balance(self, a):
        if len(a) != 1: raise Bad
        self.customer(a[0][1]); self.says(a[0][1])
    def c_customers(self, a):
        if a: raise Bad
        for c in sorted(self.known): self.says(c)
    def c_limit(self, a):
        if len(a) != 2: raise Bad
        m = None if a[1] == (False, 'none') else self.amt(a[1], True)
        self.customer(a[0][1])
        if m is None: self.limits.pop(a[0][1], None)
        else: self.limits[a[0][1]] = m

COMMANDS = dict(product=1, receive=1, order=1, add=1, remove=1, place=1, cancel=1, ship=1, show=1, stock=1, orders=1,
                bulk=2, code=2, use=2, warehouse=3, move=3, pay=4, balance=4, customers=4, limit=4)
COMMANDS['return'] = 4

def run(stage, script):
    shop = Shop(stage)
    for l in script.split('\n'): shop.line(l)
    return shop.out

if __name__ == '__main__':
    print('\n'.join(run(int(sys.argv[1]), sys.stdin.read())))
