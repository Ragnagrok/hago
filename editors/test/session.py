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


STORE = """module Store (Item (..), total) where

-- | What is sold.
data Item = Item {name :: String, price :: Int}
  deriving (Eq, Show)

-- | The price of everything.
total :: [Item] -> Int
total = sum . map (.price)
"""

BUY = """module Main where

import Data.List (sortOn)
import qualified Data.Map as Map
import Store

byName :: [Item] -> Map.Map String Item
byName items = foldr add Map.empty items
  where
    add item known = Map.insert item.name item known

twice x = x + x

main :: IO ()
main = do
  let items = [Item "pen" 3, Item {name = "ink", price = 7}]
      dear = filter (\\i -> i.price > 5) items
  line <- getLine
  putStrLn (line ++ show (twice (total dear)))
  print (map (.name) (sortOn (.price) items), byName items)
"""


def questions(e, write):
    """What a name is, where it is defined, what fits, and what can be done about a problem."""
    write('Store.hgo', STORE)
    write('Buy.hgo', BUY)
    same('the program that is asked about', e.open('Buy.hgo'), [])

    def ask(method, up, **more):
        """About the place where a start of the program ends."""
        return e.ask('textDocument/' + method, {'textDocument': {'uri': e.uri('Buy.hgo')}, **more,
                                                'position': {'line': up.count('\n'), 'character': len(up) - up.rfind('\n') - 1}})

    def upto(text, before, after=''):
        """The program until between two texts that are together once in it."""
        assert text.count(before + after) == 1, before + after
        return text[:text.index(before + after) + len(before)]

    def hover(before, after=''):
        r = ask('hover', upto(BUY, before, after))
        return r and r['contents']['value'].replace('```haskell\n', '').replace('\n```', '').strip().split('\n')

    def definition(before, after=''):
        r = ask('definition', upto(BUY, before, after))
        return r and (os.path.basename(r['uri']), r['range']['start']['line'], r['range']['start']['character'])

    same('a variable', hover('(twice (total de', 'ar'), ['dear :: [Item]'])
    same('where it is bound', definition('(twice (total de', 'ar'), ('Buy.hgo', 16, 6))
    same('a variable of a lambda, by its binding', hover('(\\', 'i ->'), ['i :: Item'])
    same('a local function, before its definition', definition('foldr ', 'add'), ('Buy.hgo', 9, 4))
    same('one that a bind has', definition('putStrLn (', 'line'), ('Buy.hgo', 17, 2))
    same('a function of another module', hover('(twice (to', 'tal'), ['total :: [Item] -> Int', '', 'The price of everything.', '', '*Store*'])
    same('which is there', definition('(twice (to', 'tal'), ('Store.hgo', 7, 0))
    same('a field', hover('i.pri', 'ce >'), ['.price :: Int', '', 'A field of Item.'])
    same('which is there', definition('i.pri', 'ce >'), ('Store.hgo', 3, 34))
    same('a constructor', hover('[It', 'em "pen"')[:4], ['data Item = Item { name :: String, price :: Int }', '', '-- here', 'Item :: String -> Int -> Item'])
    same('the library, and its type here', hover('(sort', 'On (')[:4],
         ['sortOn :: Ord b => (a -> b) -> [a] -> [a]', '', '-- here', 'sortOn :: (Item -> Int) -> [Item] -> [Item]'])
    there = ask('definition', upto(BUY, 'Map.ins', 'ert'))
    path, at = there['uri'][len('file://'):], there['range']['start']['line']
    same('its source', open(path, encoding='utf-8').read().split('\n')[at].startswith('insert ::'), True)
    same('one without a signature', hover('tw', 'ice x'), ['twice :: Num a => a -> a'])
    same('a type that no source declares', hover('main :: ', 'IO')[:1], ['type IO'])
    same('nothing', (hover('main = ', 'do'), definition('"in', 'k"')), (None, None))

    def completion(old, new, after=''):
        """What is offered after new, written in place of old."""
        up = upto(BUY, '', old) + new
        e.change('Buy.hgo', up + after + BUY[len(upto(BUY, old)):])
        r = ask('completion', up)
        return r and [i['label'] for i in r['items']]

    same('what fits goes first', completion('twice (total dear)', 'twice (', ')')[:2], ['total', 'toInt'])
    same('and what is of that type', completion('twice (total dear)', 'twice (total it', ')')[:1], ['items'])
    same('of a module', completion('Map.insert', 'Map.ins'), ['insert', 'insertWith', 'insertWithKey', 'insertLookupWithKey'])
    same('first what fits there', completion('Map.insert', 'Map.')[:1], ['insert'])
    same('the fields', completion('i.price', 'i.'), ['name', 'price'])
    same('of a list, none', completion('i.price', 'items.'), [])
    same('a module', completion('import Store', 'import Data.Mayb'), ['Data.Maybe'])
    same('what it exports', completion('import Store', 'import Store (to', ')'), ['total'])
    same('with an error of syntax after it', completion('print (map (.name)', 'print (let in map (.na')[:1], ['name'])
    same('in a text, nothing', completion('"pen"', '"pen to'), None)

    def fixes(text, line):
        found = e.change('Buy.hgo', text)
        problems = [{'range': {'start': {'line': l, 'character': a}, 'end': {'line': l, 'character': b}}, 'message': m} for l, a, b, _, m in found]
        at = {'line': line, 'character': 0}
        r = e.ask('textDocument/codeAction', {'textDocument': {'uri': e.uri('Buy.hgo')}, 'range': {'start': at, 'end': at}, 'context': {'diagnostics': problems}})
        return [(x['title'], [(c['range']['start']['line'], c['range']['end']['line'], c['newText']) for c in x['edit']['changes'][e.uri('Buy.hgo')]]) for x in r]

    same('a signature', fixes(BUY, 11), [('Add the signature twice :: Num a => a -> a', [(11, 11, 'twice :: Num a => a -> a\n')])])
    same('a name to correct', fixes(BUY.replace('filter (', 'filtr ('), 16), [('Write filter', [(16, 16, 'filter')])])
    same('an import', fixes(BUY.replace('print (map', 'print (isJust (Just 1)) >> print (map'), 19),
         [('Import isJust from Data.Maybe', [(5, 5, 'import Data.Maybe (isJust)\n')])])
    same('one more name of an import', fixes(BUY.replace('filter (', 'partition ('), 16)[:1],
         [('Import partition from Data.List', [(2, 2, 'import Data.List (sortOn, partition)')])])
    # a definition with an error keeps what is known of it, and of the others
    wrong = BUY.replace('show (twice', 'not (twice')
    same('with an error', len(e.change('Buy.hgo', wrong)) > 0, True)
    same('the type of a variable of it', ask('hover', upto(wrong, '(total de', 'ar'))['contents']['value'].split('\n')[1], 'dear :: [Item]')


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

    questions(e, write)

    same('what it does not have', e.ask('textDocument/nothing', at)['code'], -32601)
    same('shutdown', e.ask('shutdown', None), None)
    e.notify('exit', None)
    same('its exit code', e.server.wait(timeout=20), 0)


if __name__ == '__main__':
    with tempfile.TemporaryDirectory() as directory:
        session(os.path.abspath(sys.argv[1]), os.path.realpath(directory))
    if failures:
        sys.exit(1)
    print('a session with hago lsp is as expected')
