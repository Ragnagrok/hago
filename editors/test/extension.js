// The VS Code extension with a stand-in for VS Code: node editors/test/extension.js HAGO DIR,
// where DIR is an empty directory. It opens a program, types an error in it, and asks for its
// layout and its outline, which `hago lsp` answers.
'use strict';
const assert = require('assert');
const path = require('path'), Module = require('module'), fs = require('fs');
const [hago, root] = process.argv.slice(2);
const on = {}, providers = {}, shown = [];
let arrived = null;
const ev = n => f => { on[n] = f; return { dispose() {} }; };
const text = 'module Main where\n\nmain :: IO ()\nmain = print (1 + (2 :: Int))\n';
fs.writeFileSync(path.join(root, 'Main.hgo'), text);
const doc = { languageId: 'hago', version: 1, uri: { scheme: 'file', toString: () => 'file://' + root + '/Main.hgo' }, t: text, getText() { return this.t; } };
const vscode = {
  window: { createOutputChannel: () => ({ append: t => process.stderr.write(t), appendLine: t => console.error(t), dispose() {} }), showWarningMessage: m => console.log('WARNING', m) },
  languages: { createDiagnosticCollection: () => ({ set: (u, d) => { shown.push(d); if (arrived) arrived(); }, clear() {}, dispose() {} }),
    registerDocumentFormattingEditProvider: (_, p) => { providers.format = p; }, registerDocumentSymbolProvider: (_, p) => { providers.symbols = p; },
    registerHoverProvider: (_, p) => { providers.hover = p; }, registerDefinitionProvider: (_, p) => { providers.definition = p; },
    registerCompletionItemProvider: (_, p) => { providers.completion = p; }, registerCodeActionsProvider: (_, p) => { providers.actions = p; } },
  workspace: { getConfiguration: () => ({ get: (n, o) => n === 'path' ? hago : o }), textDocuments: [doc], workspaceFolders: undefined,
    createFileSystemWatcher: () => ({ onDidCreate() {}, onDidChange() {}, onDidDelete() {} }),
    onDidOpenTextDocument: ev('open'), onDidChangeTextDocument: ev('change'), onDidSaveTextDocument: ev('save'), onDidCloseTextDocument: ev('close'), onDidChangeConfiguration: ev('config') },
  commands: { registerCommand() {} }, Uri: { parse: u => u },
  Range: class { constructor(...a) { this.a = a; } }, Diagnostic: class { constructor(r, m, s) { Object.assign(this, { r, m, s }); } },
  Hover: class { constructor(m, r) { Object.assign(this, { text: m.text, r }); } }, MarkdownString: class { constructor(t) { this.text = t; } },
  Location: class { constructor(uri, r) { Object.assign(this, { uri, r }); } },
  CompletionList: class { constructor(items, more) { Object.assign(this, { items, more }); } }, CompletionItem: class { constructor(l, k) { Object.assign(this, { label: l, k }); } },
  CodeActionKind: { QuickFix: 'quickfix' }, CodeAction: class { constructor(t) { this.title = t; } }, WorkspaceEdit: class { set(_, es) { this.changes = es; } },
  TextEdit: { replace: (r, t) => ({ r: r.a, t }) }, DocumentSymbol: class { constructor(n, d, k, r) { Object.assign(this, { n, k, r: r.a }); } },
};
const load = Module._load;
Module._load = (n, ...r) => n === 'vscode' ? vscode : load(n, ...r);
// what the extension shows next
const next = async () => {
  if (shown.length === 0) await new Promise(r => { arrived = r; });
  arrived = null;
  return shown.shift();
};
const late = setTimeout(() => { console.error('nothing came in a minute'); process.exit(1); }, 60000);
(async () => {
  const extension = require('../vscode/extension.js');
  await extension.activate({ subscriptions: [] });
  assert.deepStrictEqual(await next(), []);
  doc.t = text.replace('1 +', '"x"   +');
  doc.version = 2;
  on.change({ document: doc, contentChanges: [{}] });
  const [problem, ...others] = await next();
  assert.strictEqual(others.length, 0);
  assert.deepStrictEqual([problem.r.a, problem.s, problem.source], [[3, 22, 3, 23], 0, 'hago']);
  assert.match(problem.m, /^in main: type mismatch: expected String, got Int/);
  assert.deepStrictEqual(await providers.format.provideDocumentFormattingEdits(doc), [{ r: [3, 0, 4, 0], t: 'main = print ("x" + (2 :: Int))\n' }]);
  assert.deepStrictEqual((await providers.symbols.provideDocumentSymbols(doc)).map(x => [x.n, x.k, x.r]), [['main', 11, [2, 0, 3, 33]]]);
  const position = { line: 3, character: 9 };
  assert.match((await providers.hover.provideHover(doc, position)).text, /^```haskell\nprint :: Show a => a -> IO \(\)\n/);
  assert.match((await providers.definition.provideDefinition(doc, position)).uri, /Prelude\.hgo$/);
  const completion = await providers.completion.provideCompletionItems(doc, { line: 3, character: 12 });
  assert.deepStrictEqual(completion.items.map(i => [i.label, i.detail, i.range.a]), [['print', 'Show a => a -> IO ()', [3, 7, 3, 12]]]);
  doc.t = text.replace('print', 'prnt');
  doc.version = 3;
  on.change({ document: doc, contentChanges: [{}] });
  const wrong = (await next())[0];
  const at = { start: { line: 3, character: 7 }, end: { line: 3, character: 11 } };
  const [action] = await providers.actions.provideCodeActions(doc, at, { diagnostics: [{ source: 'hago', range: at, message: wrong.m }] });
  assert.deepStrictEqual([action.title, action.edit.changes], ['Write print', [{ r: [3, 7, 3, 11], t: 'print' }]]);
  await extension.deactivate();
  clearTimeout(late);
  console.log('the VS Code extension is as expected');
})().catch(e => { console.error(e); process.exit(1); });
