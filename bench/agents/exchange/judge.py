#!/usr/bin/env python3
"""judge.py DIR STAGE: builds the shop of DIR with Go's race detector, serves it with an
exchange of this script's own, and checks it by hand and under load. Prints one line of
JSON: what passed, what failed, the races the detector saw, the answers that were 500,
and whether it died.

The exchange: GET /price/SKU answers after a delay with a price in cents.
  SKU f<N>...  always N cents         s...  waits exactly 200 ms
  down...      503                    slow...  waits 2.5 s
  t...         503 the first time it is asked, then a price
  anything else: a new price from 100 to 999 at each call, after 50 to 200 ms
"""
import http.client, http.server, json, os, random, re, shutil, socket, subprocess, sys, tempfile, threading, time

HAGO = os.environ.get('HAGO_BIN', '/home/sawa/.cache/hago-long/bin')

calls = {}          # sku -> number of calls
given = {}          # sku -> list of prices given
lock = threading.Lock()


class Exchange(http.server.BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'

    def log_message(self, *a):
        pass

    def do_GET(self):
        m = re.fullmatch(r'/price/([A-Za-z0-9]+)', self.path)
        if not m:
            return self.reply(404, 'not found')
        sku = m.group(1)
        with lock:
            calls[sku] = calls.get(sku, 0) + 1
            first = calls[sku] == 1
        if sku.startswith('slow'):
            time.sleep(2.5)
        elif sku.startswith('s'):
            time.sleep(0.2)
        else:
            time.sleep(random.uniform(0.05, 0.2))
        if sku.startswith('down') or (sku.startswith('t') and first):
            return self.reply(503, 'down')
        f = re.match(r'f(\d+)', sku)
        price = int(f.group(1)) if f else random.randint(100, 999)
        with lock:
            given.setdefault(sku, []).append(price)
        self.reply(200, str(price))

    def reply(self, st, body):
        b = body.encode()
        self.send_response(st)
        self.send_header('Content-Length', str(len(b)))
        self.end_headers()
        self.wfile.write(b)


def build(d, out):
    env = dict(os.environ, PATH=HAGO + ':' + os.environ['PATH'])
    if os.path.exists(os.path.join(d, 'go.mod')):
        r = subprocess.run(['go', 'build', '-race', '-o', out, '.'], cwd=d, capture_output=True, text=True, env=env)
    else:
        g = os.path.join(os.path.dirname(out), 'main.go')
        r = subprocess.run(['hago', 'build', 'Main.hgo', '-o', g], cwd=d, capture_output=True, text=True, env=env)
        if r.returncode == 0:
            r = subprocess.run(['go', 'build', '-race', '-o', out, 'main.go'], cwd=os.path.dirname(out), capture_output=True, text=True, env=env)
    if r.returncode != 0:
        sys.exit(json.dumps({'built': False, 'why': (r.stdout + r.stderr)[-800:]}))


def free_port():
    s = socket.socket(); s.bind(('127.0.0.1', 0)); p = s.getsockname()[1]; s.close(); return p


stats = {'500': 0, 'lost': 0}
results = []


class Client:
    def __init__(self, port):
        self.port = port; self.c = None

    def __call__(self, method, path):
        for _ in range(3):
            try:
                if self.c is None:
                    self.c = http.client.HTTPConnection('127.0.0.1', self.port, timeout=30)
                self.c.request(method, path)
                r = self.c.getresponse()
                body = r.read().decode(errors='replace').strip()
                if r.status == 500:
                    stats['500'] += 1
                return r.status, body
            except (ConnectionError, http.client.HTTPException, socket.timeout, OSError):
                self.c = None
                time.sleep(0.05)
        stats['lost'] += 1
        return 0, ''


def check(name, ok, detail=''):
    results.append((name, bool(ok), detail))


def together(n, work):
    out = [None] * n
    gate = threading.Barrier(n)

    def run(i):
        c = Client(PORT)
        c('GET', '/stats')  # a connection before the gate
        gate.wait()
        out[i] = work(i, c)
    ts = [threading.Thread(target=run, args=(i,)) for i in range(n)]
    for t in ts: t.start()
    for t in ts: t.join()
    return out


def num(call, path):
    st, b = call('GET', path)
    try:
        return int(b) if st == 200 else None
    except ValueError:
        return None


def by_hand(call, stage):
    exp = [
        ('PUT', '/accounts/ana?balance=1000', 201, 'created'), ('PUT', '/accounts/ana?balance=5', 409, 'exists'),
        ('PUT', '/accounts/bo?balance=0', 201, 'created'), ('PUT', '/accounts/b-o?balance=1', 400, 'bad id'),
        ('PUT', '/accounts/x?balance=-1', 400, 'bad amount'), ('PUT', '/accounts/x', 400, 'bad amount'),
        ('PUT', '/items/f120?stock=5', 201, 'created'), ('PUT', '/items/f120?stock=5', 409, 'exists'),
        ('PUT', '/items/down1?stock=5', 201, 'created'), ('PUT', '/items/slow1?stock=5', 201, 'created'),
        ('PUT', '/items/f999?stock=0', 201, 'created'),
        ('POST', '/orders?account=ana&item=f120&qty=2', 201, '1 240'),
        ('GET', '/accounts/ana', 200, '760'), ('GET', '/items/f120', 200, '3'),
        ('POST', '/orders?account=ana&item=f120&qty=4', 409, 'no stock'),
        ('POST', '/orders?account=bo&item=f120&qty=1', 409, 'insufficient'),
        ('POST', '/orders?account=ana&item=f999&qty=1', 409, 'no stock'),
        ('POST', '/orders?account=ana&item=down1&qty=1', 502, 'exchange down'),
        ('POST', '/orders?account=ana&item=slow1&qty=1', 502, 'exchange down'),
        ('POST', '/orders?account=nobody&item=f120&qty=1', 404, 'no account'),
        ('POST', '/orders?account=ana&item=none&qty=1', 404, 'no item'),
        ('POST', '/orders?account=nobody&item=none&qty=0', 400, 'bad amount'),
        ('POST', '/orders?account=a_a&item=none&qty=0', 400, 'bad id'),
        ('POST', '/orders?account=ana&item=f120&qty=1000001', 400, 'bad amount'),
        ('POST', '/orders?account=ana&item=f120&qty=1', 201, '2 120'),
        ('GET', '/accounts/ana', 200, '640'), ('GET', '/items/f120', 200, '2'),
        ('GET', '/accounts/x', 404, 'no account'), ('GET', '/items/x', 404, 'no item'),
        ('GET', '/nothing', 404, 'not found'), ('DELETE', '/accounts/ana', 404, 'not found'),
    ]
    if stage >= 2:
        exp += [
            ('GET', '/orders/1', 200, 'ana f120 2 240'),
            ('DELETE', '/orders/1', 200, 'ok'), ('DELETE', '/orders/1', 410, 'cancelled'),
            ('DELETE', '/orders/9', 404, 'no order'), ('DELETE', '/orders/x', 404, 'no order'),
            ('GET', '/orders/1', 200, 'ana f120 2 240 cancelled'),
            ('GET', '/accounts/ana', 200, '880'), ('GET', '/items/f120', 200, '4'),
            ('GET', '/stats', 200, 'STATS2'),
        ]
    else:
        exp += [('GET', '/stats', 200, 'orders 2 refused 3 down 2')]
    bad = []
    for m, p, st, body in exp:
        if body == 'STATS2':
            body = f'orders 2 refused 3 down 2 cancelled 1 calls {sum(calls.values())}'
        got = call(m, p)
        if got != (st, body):
            bad.append(f'{m} {p}: {got[0]} {got[1]!r}, not {st} {body!r}')
    check('by hand', not bad, '; '.join(bad[:4]))


def under_load(call, stage):
    counts = {'orders': 2, 'refused': 3, 'down': 2}

    # 1. a hundred orders at once, each waiting 200 ms for its price: within a second
    for i in range(100): call('PUT', f'/accounts/w{i}?balance=100000')
    for i in range(100): call('PUT', f'/items/sw{i}?stock=10')
    t0 = time.monotonic()
    r = together(100, lambda i, c: c('POST', f'/orders?account=w{i}&item=sw{i}&qty=1'))
    took = time.monotonic() - t0
    ok = [x for x in r if x[0] == 201]
    counts['orders'] += len(ok)
    check('orders do not wait for each other', len(ok) == 100 and took < 1.5, f'{len(ok)} answered 201 in {took:.2f} s')
    # and they do not wait for one that waits on another item
    call('PUT', '/accounts/quick?balance=1000000'); call('PUT', '/items/f5?stock=100000')
    call('PUT', '/items/slowx?stock=1')
    t = threading.Thread(target=lambda: Client(PORT)('POST', '/orders?account=quick&item=slowx&qty=1')); t.start()
    time.sleep(0.2)
    t0 = time.monotonic(); st = Client(PORT)('GET', '/accounts/quick')[0]; took2 = time.monotonic() - t0
    t.join(); counts['down'] += 1
    check('a read does not wait for an order that waits', st == 200 and took2 < 0.5, f'{took2:.2f} s')

    # 2. 60 orders for the last 10 units: 10 are made
    call('PUT', '/items/rare?stock=10')
    for i in range(60): call('PUT', f'/accounts/z{i}?balance=100000')
    r = together(60, lambda i, c: c('POST', f'/orders?account=z{i}&item=rare&qty=1')[0])
    stock = num(call, '/items/rare')
    counts['orders'] += r.count(201); counts['refused'] += r.count(409)
    check('stock is never sold twice', r.count(201) == 10 and r.count(409) == 50 and stock == 0,
          f'{r.count(201)} made, stock {stock}')

    # 3. 40 orders of 100 from an account of 1000: 10 are made
    call('PUT', '/accounts/poor?balance=1000'); call('PUT', '/items/f100?stock=1000')
    r = together(40, lambda i, c: c('POST', '/orders?account=poor&item=f100&qty=1')[0])
    bal = num(call, '/accounts/poor')
    counts['orders'] += r.count(201); counts['refused'] += r.count(409)
    check('an account never pays more than it has', r.count(201) == 10 and bal == 0, f'{r.count(201)} made, balance {bal}')

    # 4. every kind at once on three accounts and three items whose prices move
    accts = ['m1', 'm2', 'm3']; items = ['rx1', 'rx2', 'rx3']
    for a in accts: call('PUT', f'/accounts/{a}?balance=200000')
    for s in items: call('PUT', f'/items/{s}?stock=300')
    made = []

    def mixed(i, c):
        out = []
        for _ in range(8):
            a, s, q = random.choice(accts), random.choice(items), random.randint(1, 20)
            st, b = c('POST', f'/orders?account={a}&item={s}&qty={q}')
            out.append((a, s, q, st, b))
        return out
    seen_neg = []
    stop = threading.Event()

    def reader():
        c = Client(PORT)
        while not stop.is_set():
            for a in accts:
                v = num(c, '/accounts/' + a)
                if v is not None and v < 0: seen_neg.append(v)
    rd = threading.Thread(target=reader); rd.start()
    rs = [x for xs in together(32, mixed) for x in xs]
    stop.set(); rd.join()
    used = {s: list(given.get(s, [])) for s in items}
    want_b = {a: 200000 for a in accts}; want_s = {s: 300 for s in items}; wrong = []
    for a, s, q, st, b in rs:
        if st == 201:
            oid, total = map(int, b.split())
            made.append((oid, a, s, q, total))
            want_b[a] -= total; want_s[s] -= q
            p, rem = divmod(total, q)
            if rem or p not in used[s]: wrong.append(f'{s}: {total} for {q} is no price the exchange gave')
            elif stage == 1: used[s].remove(p)
    counts['orders'] += sum(1 for x in rs if x[3] == 201); counts['refused'] += sum(1 for x in rs if x[3] == 409)
    got_b = {a: num(call, '/accounts/' + a) for a in accts}; got_s = {s: num(call, '/items/' + s) for s in items}
    check('every order takes what it says, with a price the exchange gave', not wrong and got_b == want_b and got_s == want_s
          and not seen_neg, f'{wrong[:2]} {got_b} vs {want_b}, {got_s} vs {want_s}, negative {seen_neg[:2]}')
    ids = [m[0] for m in made]
    check('order ids are not given twice', len(ids) == len(set(ids)), f'{len(ids) - len(set(ids))} repeated')
    return counts, made


def stage_two(call, counts, made):
    # 5. a hundred orders for one item at once: one call
    call('PUT', '/items/sone?stock=100000')
    for i in range(100): call('PUT', f'/accounts/o{i}?balance=100000')
    t0 = time.monotonic()
    r = together(100, lambda i, c: c('POST', f'/orders?account=o{i}&item=sone&qty=1'))
    took = time.monotonic() - t0
    totals = {b.split()[1] for st, b in r if st == 201}
    counts['orders'] += sum(1 for st, _ in r if st == 201)
    check('a hundred orders for one item make one call', calls.get('sone') == 1 and len(totals) == 1 and took < 1.5,
          f'{calls.get("sone")} calls, {len(totals)} prices, {took:.2f} s')
    # ten items: ten calls
    for k in range(10): call('PUT', f'/items/sten{k}?stock=100000')
    r = together(100, lambda i, c: c('POST', f'/orders?account=o{i}&item=sten{i % 10}&qty=1')[0])
    counts['orders'] += r.count(201)
    n = [calls.get(f'sten{k}', 0) for k in range(10)]
    check('a hundred orders for ten items make ten calls', n == [1] * 10 and r.count(201) == 100, f'{n}')

    # 6. kept for 500 ms, not longer
    call('PUT', '/items/rkeep?stock=1000'); call('PUT', '/accounts/keep?balance=10000000')
    st1 = call('POST', '/orders?account=keep&item=rkeep&qty=1')[0]
    time.sleep(0.25)
    st2 = call('POST', '/orders?account=keep&item=rkeep&qty=1')[0]
    a = calls.get('rkeep', 0)
    time.sleep(0.7)
    st3 = call('POST', '/orders?account=keep&item=rkeep&qty=1')[0]
    b = calls.get('rkeep', 0)
    counts['orders'] += [st1, st2, st3].count(201)
    check('a price is kept 500 ms, and then asked again', (a, b) == (1, 2) and [st1, st2, st3] == [201] * 3, f'calls {a} then {b}')

    # 7. a call that fails is shared, and not kept
    call('PUT', '/items/tfail?stock=1000')
    r = together(20, lambda i, c: c('POST', f'/orders?account=o{i}&item=tfail&qty=1')[0])
    after = calls.get('tfail', 0)
    st = call('POST', '/orders?account=o0&item=tfail&qty=1')[0]
    counts['down'] += r.count(502); counts['orders'] += int(st == 201)
    check('a call that fails is shared and not kept', r == [502] * 20 and after == 1 and st == 201 and calls.get('tfail') == 2,
          f'{r.count(502)} down, calls {after} then {calls.get("tfail")}, then {st}')

    # 8. each order cancelled twice at once: once
    call('PUT', '/accounts/cc?balance=1000000'); call('PUT', '/items/f50?stock=1000')
    ids = []
    for _ in range(40):
        st, b = call('POST', '/orders?account=cc&item=f50&qty=2')
        if st == 201: ids.append(int(b.split()[0]))
    counts['orders'] += len(ids)
    bad = []
    for oid in ids:
        r = together(2, lambda i, c: c('DELETE', f'/orders/{oid}')[0])
        if sorted(r) != [200, 410]: bad.append(f'{oid}: {r}')
    counts['cancelled'] = 1 + len(ids)
    bal, stock = num(call, '/accounts/cc'), num(call, '/items/f50')
    check('an order cancelled twice at once is cancelled once', not bad and bal == 1000000 and stock == 1000,
          f'{bad[:3]}, balance {bal}, stock {stock}')

    # 9. cancels and orders at once on one account
    call('PUT', '/accounts/edge?balance=5000'); call('PUT', '/items/f500?stock=100000')
    first = []
    for _ in range(10):
        st, b = call('POST', '/orders?account=edge&item=f500&qty=1')
        if st == 201: first.append(int(b.split()[0]))
    counts['orders'] += len(first)

    def churn(i, c):
        if i < 10:
            return ('cancel', c('DELETE', f'/orders/{first[i]}')[0])
        return ('order', c('POST', '/orders?account=edge&item=f500&qty=1')[0])
    r = together(30, churn)
    cancels = sum(1 for k, st in r if k == 'cancel' and st == 200)
    orders = sum(1 for k, st in r if k == 'order' and st == 201)
    counts['cancelled'] += cancels; counts['orders'] += orders; counts['refused'] += sum(1 for k, st in r if k == 'order' and st == 409)
    bal = num(call, '/accounts/edge')
    check('cancels and orders at once keep the account', cancels == 10 and bal == 5000 - 500 * (10 - cancels + orders) and bal >= 0
          and orders <= 10, f'{cancels} cancelled, {orders} made, balance {bal}')
    return counts


def main():
    global PORT
    d, stage = os.path.abspath(sys.argv[1]), int(sys.argv[2])
    tmp = tempfile.mkdtemp(prefix='exch-judge-')
    exe = os.path.join(tmp, 'shop')
    build(d, exe)
    class Quiet(http.server.ThreadingHTTPServer):
        def handle_error(self, request, client_address):
            pass  # a client that gave up waiting
    ex = Quiet(('127.0.0.1', 0), Exchange)
    ex.daemon_threads = True
    threading.Thread(target=ex.serve_forever, daemon=True).start()
    PORT = free_port()
    errf = open(os.path.join(tmp, 'stderr'), 'w')
    p = subprocess.Popen([exe, str(PORT), f'http://127.0.0.1:{ex.server_address[1]}'], stdout=subprocess.DEVNULL, stderr=errf,
                         env=dict(os.environ, GORACE='halt_on_error=0'))
    for _ in range(100):
        try:
            socket.create_connection(('127.0.0.1', PORT), timeout=0.2).close(); break
        except OSError:
            time.sleep(0.1)
    call = Client(PORT)
    try:
        by_hand(call, stage)
        counts, made = under_load(call, stage)
        if stage >= 2:
            counts = stage_two(call, counts, made)
        names = ['orders', 'refused', 'down'] + (['cancelled', 'calls'] if stage >= 2 else [])
        counts['calls'] = sum(calls.values())
        st, b = call('GET', '/stats')
        line = ' '.join(f'{k} {counts[k]}' for k in names)
        check('the counts lose none', b == line, f'{b!r}, not {line!r}')
    finally:
        alive = p.poll() is None
        p.terminate()
        try: p.wait(5)
        except subprocess.TimeoutExpired: p.kill()
        errf.close()
        ex.shutdown()
    err = open(os.path.join(tmp, 'stderr')).read()
    races = err.count('WARNING: DATA RACE')
    fatal = 'fatal error' in err or 'panic' in err
    shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps({'ok': sum(1 for r in results if r[1]), 'of': len(results), 'races': races,
                      '500': stats['500'], 'lost': stats['lost'], 'died': (not alive) or fatal,
                      'failed': [f'{n}: {d}' for n, ok, d in results if not ok]}))


if __name__ == '__main__':
    main()
