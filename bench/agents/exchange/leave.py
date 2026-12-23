#!/usr/bin/env python3
"""leave.py DIR: the client whose order asks the exchange goes away while it waits; the
orders that wait for the same call must still be answered. Prints how many were, and in
how long."""
import importlib.util, os, socket, subprocess, sys, tempfile, threading, time, http.server, http.client
spec = importlib.util.spec_from_file_location('judge', os.path.join(os.path.dirname(__file__), 'judge.py'))
j = importlib.util.module_from_spec(spec); spec.loader.exec_module(j)
d = os.path.abspath(sys.argv[1]); tmp = tempfile.mkdtemp(); exe = os.path.join(tmp, 'shop'); j.build(d, exe)
class Q(http.server.ThreadingHTTPServer):
    def handle_error(self, *a): pass
ex = Q(('127.0.0.1', 0), j.Exchange); ex.daemon_threads = True
threading.Thread(target=ex.serve_forever, daemon=True).start()
port = j.free_port()
p = subprocess.Popen([exe, str(port), f'http://127.0.0.1:{ex.server_address[1]}'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(100):
    try: socket.create_connection(('127.0.0.1', port), timeout=0.2).close(); break
    except OSError: time.sleep(0.1)
j.PORT = port; c = j.Client(port)
c('PUT', '/items/sleave?stock=1000')
for i in range(10): c('PUT', f'/accounts/l{i}?balance=100000')
s = socket.create_connection(('127.0.0.1', port))
s.sendall(b'POST /orders?account=l0&item=sleave&qty=1 HTTP/1.1\r\nHost: x\r\n\r\n')
time.sleep(0.05)
out = [None] * 9
def wait(i):
    t0 = time.monotonic(); r = j.Client(port)('POST', f'/orders?account=l{i+1}&item=sleave&qty=1'); out[i] = (r[0], round(time.monotonic() - t0, 2))
ts = [threading.Thread(target=wait, args=(i,)) for i in range(9)]
for t in ts: t.start()
time.sleep(0.05); s.close()
for t in ts: t.join(10)
p.terminate(); ex.shutdown()
print(out, 'calls', j.calls.get('sleave'))
