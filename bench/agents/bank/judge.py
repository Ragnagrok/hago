#!/usr/bin/env python3
"""judge.py DIR STAGE: builds the bank of DIR with Go's race detector, serves it, and
checks it by hand and under load. Prints one line of JSON: what passed, what failed,
how many data races the detector saw, how many answers were 500, whether it died."""
import http.client, json, os, random, shutil, socket, subprocess, sys, tempfile, threading, time

HAGO = os.environ.get('HAGO_BIN', '/home/sawa/.cache/hago-long/bin')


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


class Client:
    def __init__(self, port):
        self.port = port; self.c = None

    def __call__(self, method, path):
        for attempt in range(3):
            try:
                if self.c is None:
                    self.c = http.client.HTTPConnection('127.0.0.1', self.port, timeout=20)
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


stats = {'500': 0, 'lost': 0}
results = []


def check(name, ok, detail=''):
    results.append((name, bool(ok), detail))


def together(n, work):
    """Runs work(i) on n threads that start at once; returns their results."""
    out = [None] * n
    gate = threading.Barrier(n)

    def run(i):
        gate.wait()
        out[i] = work(i)
    ts = [threading.Thread(target=run, args=(i,)) for i in range(n)]
    for t in ts: t.start()
    for t in ts: t.join()
    return out


def by_hand(call, stage):
    exp = [
        ('PUT', '/accounts/alice', 201, 'created'), ('PUT', '/accounts/alice', 409, 'exists'),
        ('PUT', '/accounts/bob', 201, 'created'), ('PUT', '/accounts/b-b', 400, 'bad id'),
        ('PUT', '/accounts/' + 'x' * 21, 400, 'bad id'), ('PUT', '/accounts/' + 'x' * 20, 201, 'created'),
        ('GET', '/accounts/alice', 200, '0' if stage == 1 else 'balance 0 available 0'),
        ('POST', '/accounts/alice/deposit?amount=500', 200, '500'),
        ('POST', '/accounts/alice/deposit?amount=0', 400, 'bad amount'),
        ('POST', '/accounts/alice/deposit?amount=1000000000001', 400, 'bad amount'),
        ('POST', '/accounts/alice/deposit?amount=12a', 400, 'bad amount'),
        ('POST', '/accounts/alice/deposit', 400, 'bad amount'),
        ('POST', '/accounts/carol/deposit?amount=5', 404, 'no account'),
        ('POST', '/accounts/b_b/deposit?amount=x', 400, 'bad id'),
        ('POST', '/accounts/carol/deposit?amount=x', 400, 'bad amount'),
        ('POST', '/accounts/alice/withdraw?amount=501', 409, 'insufficient'),
        ('POST', '/accounts/alice/withdraw?amount=100', 200, '400'),
        ('POST', '/transfer?from=alice&to=bob&amount=150', 200, 'ok'),
        ('POST', '/transfer?from=alice&to=bob&amount=251', 409, 'insufficient'),
        ('POST', '/transfer?from=alice&to=alice&amount=1', 400, 'same account'),
        ('POST', '/transfer?from=alice&to=carol&amount=1', 404, 'no account'),
        ('POST', '/transfer?from=carol&to=alice&amount=0', 400, 'bad amount'),
        ('POST', '/transfer?from=carol&to=carol&amount=5', 400, 'same account'),
        ('POST', '/transfer?from=alice&to=bob&amount=', 400, 'bad amount'),
        ('GET', '/accounts/bob', 200, '150' if stage == 1 else 'balance 150 available 150'),
        ('GET', '/accounts/nobody', 404, 'no account'),
        ('GET', '/total', 200, '400'),
        ('GET', '/stats', 200, 'deposits 1 withdrawals 1 transfers 1' if stage == 1 else
         'deposits 1 withdrawals 1 transfers 1 holds 0 captures 0 releases 0 expired 0'),
        ('DELETE', '/accounts/alice', 404, 'not found'), ('GET', '/nothing', 404, 'not found'),
    ]
    if stage >= 2:
        exp += [
            ('POST', '/accounts/alice/hold?amount=200&ms=60000', 201, '1'),
            ('GET', '/accounts/alice', 200, 'balance 250 available 50'),
            ('POST', '/accounts/alice/withdraw?amount=51', 409, 'insufficient'),
            ('POST', '/transfer?from=alice&to=bob&amount=51', 409, 'insufficient'),
            ('POST', '/accounts/alice/hold?amount=51&ms=100', 409, 'insufficient'),
            ('POST', '/accounts/alice/hold?amount=5&ms=0', 400, 'bad ms'),
            ('POST', '/accounts/alice/hold?amount=5&ms=60001', 400, 'bad ms'),
            ('POST', '/accounts/alice/hold?amount=0&ms=0', 400, 'bad amount'),
            ('POST', '/accounts/carol/hold?amount=5&ms=0', 400, 'bad ms'),
            ('POST', '/accounts/carol/hold?amount=5&ms=10', 404, 'no account'),
            ('GET', '/total', 200, '400'),
            ('GET', '/holds/1', 200, 'active'),
            ('POST', '/holds/1/capture?to=alice', 400, 'same account'),
            ('POST', '/holds/1/capture?to=carol', 404, 'no account'),
            ('POST', '/holds/1/capture?to=b-b', 400, 'bad id'),
            ('POST', '/holds/9/capture?to=bob', 404, 'no hold'),
            ('POST', '/holds/x/release', 404, 'no hold'),
            ('POST', '/holds/1/capture?to=bob', 200, 'ok'),
            ('GET', '/holds/1', 200, 'captured'),
            ('POST', '/holds/1/capture?to=bob', 410, 'ended'),
            ('POST', '/holds/1/release', 410, 'ended'),
            ('GET', '/accounts/alice', 200, 'balance 50 available 50'),
            ('GET', '/accounts/bob', 200, 'balance 350 available 350'),
            ('POST', '/accounts/bob/hold?amount=100&ms=60000', 201, '2'),
            ('POST', '/holds/2/release', 200, 'ok'),
            ('GET', '/holds/2', 200, 'released'),
            ('POST', '/holds/2/capture?to=alice', 410, 'ended'),
            ('POST', '/accounts/bob/hold?amount=300&ms=50', 201, '3'),
            ('GET', '/accounts/bob', 200, 'balance 350 available 50'),
            ('SLEEP', 0.4, 0, ''),
            ('GET', '/holds/3', 200, 'expired'),
            ('POST', '/holds/3/capture?to=alice', 410, 'ended'),
            ('GET', '/accounts/bob', 200, 'balance 350 available 350'),
            ('GET', '/stats', 200, 'deposits 1 withdrawals 1 transfers 1 holds 3 captures 1 releases 1 expired 1'),
        ]
    bad = []
    for m, p, st, body in exp:
        if m == 'SLEEP':
            time.sleep(p); continue
        got = call(m, p)
        if got != (st, body):
            bad.append(f'{m} {p}: {got[0]} {got[1]!r}, not {st} {body!r}')
    check('by hand', not bad, '; '.join(bad[:4]))


def balance(call, a, stage):
    st, b = call('GET', '/accounts/' + a)
    if st != 200: return None
    try:
        return int(b) if stage == 1 else int(b.split()[1])
    except (ValueError, IndexError):
        return None


def under_load(port, stage):
    call = Client(port)
    names = [f'n{i}' for i in range(20)]
    for a in names: call('PUT', '/accounts/' + a)

    # 1. deposits from 32 clients: none lost
    plan = [[(random.choice(names), random.randint(1, 1000)) for _ in range(150)] for _ in range(32)]

    def deposits(i):
        c = Client(port); ok = []
        for a, n in plan[i]:
            if c('POST', f'/accounts/{a}/deposit?amount={n}')[0] == 200: ok.append((a, n))
        return ok
    done = [x for r in together(32, deposits) for x in r]
    want = {a: 0 for a in names}
    for a, n in done: want[a] += n
    got = {a: balance(call, a, stage) for a in names}
    check('deposits at once lose none', len(done) == 32 * 150 and got == want,
          f'{len(done)} answered 200; ' + ', '.join(f'{a} {got[a]} not {want[a]}' for a in names if got[a] != want[a])[:200])

    # 2. transfers from 32 clients while 4 read the total: the total never moves
    total0 = int(call('GET', '/total')[1])
    stop = threading.Event(); seen = []

    def reader():
        c = Client(port)
        while not stop.is_set():
            st, b = c('GET', '/total')
            if st == 200 and b != str(total0): seen.append(b)
    readers = [threading.Thread(target=reader) for _ in range(4)]
    for t in readers: t.start()

    def transfers(i):
        c = Client(port); moved = []
        for _ in range(150):
            a, b = random.sample(names, 2); n = random.randint(1, 3000)
            st, _ = c('POST', f'/transfer?from={a}&to={b}&amount={n}')
            if st == 200: moved.append((a, b, n))
        return moved
    moved = [x for r in together(32, transfers) for x in r]
    stop.set()
    for t in readers: t.join()
    for a, b, n in moved: want[a] -= n; want[b] += n
    got = {a: balance(call, a, stage) for a in names}
    check('a total never shows a transfer in the middle', not seen, f'{len(seen)} totals were not {total0}: {seen[:3]}')
    check('transfers at once keep every balance', got == want and all(v >= 0 for v in got.values()),
          ', '.join(f'{a} {got[a]} not {want[a]}' for a in names if got[a] != want[a])[:200])

    # 3. 64 clients withdraw 10 twice from 1000: exactly 100 can
    call('PUT', '/accounts/hot'); call('POST', '/accounts/hot/deposit?amount=1000')

    def withdraws(i):
        c = Client(port)
        return [c('POST', '/accounts/hot/withdraw?amount=10') for _ in range(2)]
    ws = [x for r in together(64, withdraws) for x in r]
    oks = sorted(int(b) for st, b in ws if st == 200)
    check('withdrawals at once never go below zero', oks == list(range(0, 1000, 10)) and balance(call, 'hot', stage) == 0,
          f'{len(oks)} answered 200, balance {balance(call, "hot", stage)}')

    # 4. 32 clients make the same account: one does
    made = together(32, lambda i: Client(port)('PUT', '/accounts/same')[0])
    check('an account is made once', made.count(201) == 1 and made.count(409) == 31, f'{made.count(201)} answered 201')

    # 5. three hot accounts, every kind at once
    hot = ['h1', 'h2', 'h3']
    for a in hot: call('PUT', '/accounts/' + a); call('POST', f'/accounts/{a}/deposit?amount=5000')

    def mixed(i):
        c = Client(port); ds = []
        for _ in range(120):
            k = random.random(); n = random.randint(1, 200)
            if k < 0.3:
                a = random.choice(hot)
                if c('POST', f'/accounts/{a}/deposit?amount={n}')[0] == 200: ds.append(('d', a, n))
            elif k < 0.6:
                a = random.choice(hot)
                if c('POST', f'/accounts/{a}/withdraw?amount={n}')[0] == 200: ds.append(('w', a, -n))
            else:
                a, b = random.sample(hot, 2)
                if c('POST', f'/transfer?from={a}&to={b}&amount={n}')[0] == 200: ds += [('t', a, -n), ('u', b, n)]
        return ds
    ds = [x for r in together(32, mixed) for x in r]
    w = {a: 5000 for a in hot}
    for _, a, n in ds: w[a] += n
    g = {a: balance(call, a, stage) for a in hot}
    check('every kind at once on three accounts', g == w and all(v >= 0 for v in g.values()), f'{g} not {w}')

    kinds = [k for k, _, _ in ds]
    return {'deposits': 1 + len(done) + 1 + 3 + kinds.count('d'),
            'withdrawals': 1 + len(oks) + kinds.count('w'),
            'transfers': 1 + len(moved) + kinds.count('t')}


def holds_under_load(port):
    call = Client(port)
    accts = [f'q{i}' for i in range(8)]
    for a in accts: call('PUT', '/accounts/' + a); call('POST', f'/accounts/{a}/deposit?amount=100000')

    # 6. holds and withdrawals from one account: never more than there is
    call('PUT', '/accounts/one'); call('POST', '/accounts/one/deposit?amount=1000')

    def take(i):
        c = Client(port)
        if i % 2:
            return [c('POST', '/accounts/one/hold?amount=10&ms=60000')[0] for _ in range(2)]
        return [c('POST', '/accounts/one/withdraw?amount=10')[0] for _ in range(2)]
    r = [x for xs in together(64, take) for x in xs]
    st, b = call('GET', '/accounts/one')
    took = r.count(200) + r.count(201)
    check('holds and withdrawals at once never take more than there is', took == 100 and b.endswith('available 0'),
          f'{took} succeeded, {b}')

    # 7. captures that race expiry: each hold ends one way, and the money agrees
    total0 = int(call('GET', '/total')[1])
    made = []

    def make(i):
        c = Client(port); hs = []
        for _ in range(12):
            a = random.choice(accts); n = random.randint(1, 50); ms = random.randint(5, 40)
            st, b = c('POST', f'/accounts/{a}/hold?amount={n}&ms={ms}')
            if st == 201: hs.append((int(b), a, n, ms, time.monotonic()))
        return hs
    made = [x for xs in together(24, make) for x in xs]
    random.shuffle(made)
    chunks = [made[i::24] for i in range(24)]
    stop = threading.Event(); seen = []

    def reader():
        c = Client(port)
        while not stop.is_set():
            st, b = c('GET', '/total')
            if st == 200 and b != str(total0 + 0): seen.append(b)
    readers = [threading.Thread(target=reader) for _ in range(3)]
    for t in readers: t.start()

    def finish(i):
        c = Client(port); out = []
        for h, a, n, ms, t0 in chunks[i]:
            time.sleep(max(0, t0 + random.uniform(0, 45) / 1000 - time.monotonic()))
            b = random.choice([x for x in accts if x != a])
            if random.random() < 0.7:
                out.append((h, a, n, 'capture', b, c('POST', f'/holds/{h}/capture?to={b}')[0]))
            else:
                out.append((h, a, n, 'release', b, c('POST', f'/holds/{h}/release')[0]))
        return out
    ends = [x for xs in together(24, finish) for x in xs]
    stop.set()
    for t in readers: t.join()
    time.sleep(0.3)
    wrong = []; want = {a: 100000 for a in accts}
    for h, a, n, how, b, st in ends:
        state = call('GET', f'/holds/{h}')[1]
        if st == 200:
            if state != ('captured' if how == 'capture' else 'released'): wrong.append(f'{h} answered 200 to {how}, is {state}')
            if how == 'capture': want[a] -= n; want[b] += n
        elif st == 410:
            if state != 'expired': wrong.append(f'{h} answered 410 to {how}, is {state}')
        else:
            wrong.append(f'{h} answered {st} to {how}')
    got = {a: call('GET', '/accounts/' + a)[1] for a in accts}
    money = [f'{a} {got[a]}, not balance {want[a]} available {want[a]}' for a in accts
             if got[a] != f'balance {want[a]} available {want[a]}']
    check('a capture or a release that races the expiry: one way, once', not wrong, '; '.join(wrong[:4]))
    check('the money of captured holds moves, and only theirs', not money, '; '.join(money[:3]))
    check('a total never moves with holds', not seen, f'{len(seen)}: {seen[:3]}')

    # 8. a capture and a release of the same hold at once: one of them
    pairs = []
    for i in range(60):
        st, b = call('POST', f'/accounts/q0/hold?amount=1&ms=60000')
        if st == 201: pairs.append(int(b))
    bad = []; won = []
    for h in pairs:
        r2 = together(2, lambda i: Client(port)('POST', f'/holds/{h}/capture?to=q1' if i == 0 else f'/holds/{h}/release')[0])
        if sorted(r2) != [200, 410]: bad.append(f'{h}: {r2}')
        won.append('capture' if r2[0] == 200 else 'release' if r2[1] == 200 else '')
    check('a capture and a release at once: one of them', not bad, '; '.join(bad[:4]))
    sts = [(how, st) for h, a, n, how, b, st in ends]
    return {'deposits': len(accts) + 1, 'withdrawals': r.count(200),
            'holds': 3 + r.count(201) + len(made) + len(pairs),
            'captures': 1 + sts.count(('capture', 200)) + won.count('capture'),
            'releases': 1 + sts.count(('release', 200)) + won.count('release'),
            'expired': 1 + sum(1 for how, st in sts if st == 410)}


def main():
    d, stage = os.path.abspath(sys.argv[1]), int(sys.argv[2])
    tmp = tempfile.mkdtemp(prefix='bank-judge-')
    exe = os.path.join(tmp, 'bank')
    build(d, exe)
    port = free_port()
    errf = open(os.path.join(tmp, 'stderr'), 'w')
    p = subprocess.Popen([exe, str(port)], stdout=subprocess.DEVNULL, stderr=errf,
                         env=dict(os.environ, GORACE='halt_on_error=0'))
    for _ in range(100):
        try:
            socket.create_connection(('127.0.0.1', port), timeout=0.2).close(); break
        except OSError:
            time.sleep(0.1)
    call = Client(port)
    try:
        by_hand(call, stage)
        want = under_load(port, stage)
        if stage >= 2:
            more = holds_under_load(port)
            for k, v in more.items(): want[k] = want.get(k, 0) + v
        time.sleep(0.2)
        st, b = call('GET', '/stats')
        names = ['deposits', 'withdrawals', 'transfers'] + (['holds', 'captures', 'releases', 'expired'] if stage >= 2 else [])
        line = ' '.join(f'{k} {want[k]}' for k in names)
        check('the counts lose none', b == line, f'{b!r}, not {line!r}')
    finally:
        alive = p.poll() is None
        p.terminate()
        try: p.wait(5)
        except subprocess.TimeoutExpired: p.kill()
        errf.close()
    err = open(os.path.join(tmp, 'stderr')).read()
    races = err.count('WARNING: DATA RACE')
    fatal = 'fatal error' in err or 'panic' in err
    shutil.rmtree(tmp, ignore_errors=True)
    print(json.dumps({'ok': sum(1 for r in results if r[1]), 'of': len(results), 'races': races,
                      '500': stats['500'], 'lost': stats['lost'], 'died': (not alive) or fatal,
                      'failed': [f'{n}: {d}' for n, ok, d in results if not ok]}))


if __name__ == '__main__':
    main()
