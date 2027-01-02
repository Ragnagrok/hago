#!/usr/bin/env python3
"""A session of an editor with hago lsp: python3 editors/test/session.py HAGO

Starts the server, sends what an editor sends, and compares what comes back.
"""
import json
import os
import subprocess
import sys
import tempfile
import threading
import queue


class Editor:
    """What an editor does, over the input and output of the server."""

    def __init__(self, hago, root):
        self.server = subprocess.Popen([hago, 'lsp', '--stdio'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, cwd=root)
        self.root = root
        self.inbox = queue.Queue()
        self.last = 0
        self.versions = {}
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        out = self.server.stdout
        while True:
            size = None
            while True:
                line = out.readline()
                if not line:
                    return self.inbox.put(None)
                if line == b'\r\n':
                    break
                size = int(line.split(b':')[1])
            self.inbox.put(json.loads(out.read(size).decode('utf-8')))

    def send(self, message):
        body = json.dumps({'jsonrpc': '2.0', **message}).encode('utf-8')
        self.server.stdin.write(b'Content-Length: %d\r\n\r\n' % len(body) + body)
        self.server.stdin.flush()

    def next(self):
        m = self.inbox.get(timeout=60)
        if m is None:
            raise SystemExit('the server ended')
        return m

    def notify(self, method, params):
        self.send({'method': method, 'params': params})

    def ask(self, method, params):
        """An answer. Problems that come before it are of an older change."""
        self.last += 1
        self.send({'id': self.last, 'method': method, 'params': params})
        while True:
            m = self.next()
            if m.get('id') == self.last:
                return m['error'] if 'error' in m else m['result']

    def uri(self, name):
        return 'file://' + os.path.join(self.root, name)

    def open(self, name, text=None):
        text = open(os.path.join(self.root, name), encoding='utf-8').read() if text is None else text
        self.versions[name] = 1
        self.notify('textDocument/didOpen', {'textDocument': {'uri': self.uri(name), 'languageId': 'hago', 'version': 1, 'text': text}})
        return self.problems(name)

    def change(self, name, text):
        self.versions[name] += 1
        self.notify('textDocument/didChange', {'textDocument': {'uri': self.uri(name), 'version': self.versions[name]}, 'contentChanges': [{'text': text}]})
        return self.problems(name)

    def problems(self, name):
        """The problems of a file once its last version is checked, as the
        columns from 0 that they mark and what they say; and keeps those of the others."""
        self.others = {}
        while True:
            m = self.next()
            if m.get('method') == 'window/logMessage':
                raise SystemExit(m['params']['message'])
            if m.get('method') != 'textDocument/publishDiagnostics':
                continue
            p = m['params']
            found = [(d['range']['start']['line'], d['range']['start']['character'], d['range']['end']['character'], d['severity'], d['message']) for d in p['diagnostics']]
            self.others[os.path.relpath(p['uri'][len('file://'):], self.root)] = found
            if p['uri'] == self.uri(name) and p.get('version') == self.versions[name]:
                return found


failures = 0


def same(what, got, expected):
    global failures
    if got != expected:
        failures += 1
        print('FAIL %s:\n  got      %r\n  expected %r' % (what, got, expected))


def session(hago, root):
    def write(name, text):
        with open(os.path.join(root, name), 'w', encoding='utf-8') as f:
            f.write(text)

    write('Shop.hgo', 'module Shop (total) where\n\ntotal :: [Int] -> Int\ntotal = sum\n')
    main = 'module Main where\n\nimport Shop\n\nmain :: IO ()\nmain = print (total [1, 2])\n'
    write('Main.hgo', main)
    e = Editor(hago, root)
    hello = e.ask('initialize', {'processId': None, 'rootUri': None, 'capabilities': {}})
    same('its name', hello['serverInfo']['name'], 'hago')
    e.notify('initialized', {})

    # what is typed is checked, without saving it, and its columns are of UTF-16
    same('a program without errors', e.open('Main.hgo'), [])
    bad = e.change('Main.hgo', main.replace('print (total [1, 2])', 'putStrLn "\N{GRINNING FACE}" >> putStrLn (total [1, 2])'))
    same('an error of types', [(l, a, b, s) for l, a, b, s, _ in bad], [(5, 34, 39, 1)])
    same('and what it says', bad[0][4].split('\n')[0], 'in main: type mismatch: expected String, got Int')
    missing = e.change('Main.hgo', main.replace('total [', 'isJust ['))
    same('a name of the library', missing[0][4].split('\n\n')[1:], ['Hint: isJust is in Data.Maybe:', '    import Data.Maybe (isJust)'])
    same('a syntax error', len(e.change('Main.hgo', main.replace('[1, 2]', '[1, 2'))), 1)
    same('corrected', e.change('Main.hgo', main), [])

    # a module that another open one imports: its text is that of the editor
    same('a module', e.open('Shop.hgo'), [])
    e.change('Shop.hgo', 'module Shop (total) where\n\ntotal :: [Int] -> String\ntotal = show . sum\n')
    same('which is right', e.others['Shop.hgo'], [])
    e.change('Shop.hgo', 'module Shop (total) where\n\ntotal :: [Int] -> Int\ntotal = show\n')
    same('an error in it', [x[:4] for x in e.others['Shop.hgo']], [(3, 8, 12, 1)])
    e.notify('textDocument/didClose', {'textDocument': {'uri': e.uri('Shop.hgo')}})
    same('closed without saving it, the other is as the disk has it', e.change('Main.hgo', main), [])

    # formatting, and the outline
    messy = 'module Main where\n\nmain :: IO ()\nmain = print (1   +   2)\n\ndata Size   = Small | Big\n'
    e.change('Main.hgo', messy)
    at = {'textDocument': {'uri': e.uri('Main.hgo')}, 'options': {'tabSize': 2, 'insertSpaces': True}}
    lines = messy.splitlines(True)
    for x in reversed(e.ask('textDocument/formatting', at)):
        lines[x['range']['start']['line']:x['range']['end']['line']] = [x['newText']]
    same('formatting', ''.join(lines), messy.replace('   +   ', ' + ').replace('Size   =', 'Size ='))
    same('the outline', [(s['name'], s['range']['start']['line'], s['range']['end']['line']) for s in e.ask('textDocument/documentSymbol', at)],
         [('main', 2, 3), ('Size', 5, 5)])

    same('what it does not have', e.ask('textDocument/nothing', at)['code'], -32601)
    same('shutdown', e.ask('shutdown', None), None)
    e.notify('exit', None)
    same('its exit code', e.server.wait(timeout=20), 0)


with tempfile.TemporaryDirectory() as directory:
    session(os.path.abspath(sys.argv[1]), os.path.realpath(directory))
if failures:
    sys.exit(1)
print('a session with hago lsp is as expected')
