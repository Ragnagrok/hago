// The Hago extension: starts `hago lsp` and shows what it says: the errors of
// what is typed, what a name is and where it is defined, what can be written,
// the layout of hago fmt and the outline of a file. Plain
// JavaScript with no dependencies, so the folder can be installed as it is.
'use strict';

const vscode = require('vscode');
const { Client } = require('./client');

let client = null;
let output;
let diagnostics;
let warnedMissing = false;

const isHago = doc => doc.languageId === 'hago' && doc.uri.scheme === 'file';
const where = doc => ({ textDocument: { uri: doc.uri.toString() } });
const rangeOf = r => new vscode.Range(r.start.line, r.start.character, r.end.line, r.end.character);
const setting = (name, otherwise) => vscode.workspace.getConfiguration('hago').get(name, otherwise);

async function activate(context) {
  output = vscode.window.createOutputChannel('Hago');
  diagnostics = vscode.languages.createDiagnosticCollection('hago');
  const files = { language: 'hago', scheme: 'file' };
  const watcher = vscode.workspace.createFileSystemWatcher('**/{*.hgo,go.mod}');
  const onDisk = uri => client && client.notify('workspace/didChangeWatchedFiles', { changes: [{ uri: uri.toString(), type: 2 }] });
  context.subscriptions.push(
    output, diagnostics, watcher,
    watcher.onDidCreate(onDisk), watcher.onDidChange(onDisk), watcher.onDidDelete(onDisk),
    vscode.workspace.onDidOpenTextDocument(opened),
    vscode.workspace.onDidChangeTextDocument(e => {
      if (client && isHago(e.document) && e.contentChanges.length > 0) {
        client.notify('textDocument/didChange', {
          textDocument: { uri: e.document.uri.toString(), version: e.document.version },
          contentChanges: [{ text: e.document.getText() }],
        });
      }
    }),
    vscode.workspace.onDidSaveTextDocument(doc => { if (client && isHago(doc)) client.notify('textDocument/didSave', where(doc)); }),
    vscode.workspace.onDidCloseTextDocument(doc => { if (client && isHago(doc)) client.notify('textDocument/didClose', where(doc)); }),
    vscode.workspace.onDidChangeConfiguration(e => { if (e.affectsConfiguration('hago')) restart(); }),
    vscode.commands.registerCommand('hago.restart', restart),
    vscode.languages.registerDocumentFormattingEditProvider(files, {
      provideDocumentFormattingEdits: async doc =>
        ((await ask('textDocument/formatting', { ...where(doc), options: {} })) || []).map(e => vscode.TextEdit.replace(rangeOf(e.range), e.newText)),
    }),
    vscode.languages.registerDocumentSymbolProvider(files, {
      provideDocumentSymbols: async doc =>
        ((await ask('textDocument/documentSymbol', where(doc))) || []).map(s =>
          // the protocol counts kinds from 1, and VS Code from 0
          new vscode.DocumentSymbol(s.name, '', s.kind - 1, rangeOf(s.range), rangeOf(s.selectionRange))),
    }),
    vscode.languages.registerHoverProvider(files, {
      provideHover: async (doc, position) => {
        const r = await ask('textDocument/hover', { ...where(doc), position });
        return r && new vscode.Hover(new vscode.MarkdownString(r.contents.value), rangeOf(r.range));
      },
    }),
    vscode.languages.registerDefinitionProvider(files, {
      provideDefinition: async (doc, position) => {
        const r = await ask('textDocument/definition', { ...where(doc), position });
        return r && new vscode.Location(vscode.Uri.parse(r.uri), rangeOf(r.range));
      },
    }),
    vscode.languages.registerCompletionItemProvider(files, {
      provideCompletionItems: async (doc, position) => {
        const r = await ask('textDocument/completion', { ...where(doc), position });
        return r && new vscode.CompletionList(r.items.map(i => {
          const item = new vscode.CompletionItem(i.label, i.kind - 1);
          item.detail = i.detail;
          item.sortText = i.sortText;
          item.range = rangeOf(i.textEdit.range);
          item.insertText = i.textEdit.newText;
          return item;
        }), r.isIncomplete);
      },
    }, '.'),
    vscode.languages.registerCodeActionsProvider(files, {
      provideCodeActions: async (doc, range, context) => {
        const problems = context.diagnostics.filter(d => d.source === 'hago').map(d => ({ range: d.range, message: d.message }));
        const r = await ask('textDocument/codeAction', { ...where(doc), range, context: { diagnostics: problems } });
        return (r || []).map(a => {
          const action = new vscode.CodeAction(a.title, vscode.CodeActionKind.QuickFix);
          action.edit = new vscode.WorkspaceEdit();
          for (const [uri, edits] of Object.entries(a.edit.changes)) {
            action.edit.set(vscode.Uri.parse(uri), edits.map(e => vscode.TextEdit.replace(rangeOf(e.range), e.newText)));
          }
          return action;
        });
      },
    }, { providedCodeActionKinds: [vscode.CodeActionKind.QuickFix] }),
  );
  await start();
}

function opened(doc) {
  if (client && isHago(doc)) {
    client.notify('textDocument/didOpen', { textDocument: { uri: doc.uri.toString(), languageId: 'hago', version: doc.version, text: doc.getText() } });
  }
}

// Nothing, when there is no server or it cannot say.
async function ask(method, params) {
  if (!client) return null;
  try {
    return await client.ask(method, params);
  } catch (e) {
    output.appendLine(String(e.message));
    return null;
  }
}

async function start() {
  const command = setting('path', 'hago');
  const folder = vscode.workspace.workspaceFolders && vscode.workspace.workspaceFolders[0];
  const args = ['lsp'].concat(...setting('include', []).map(dir => ['-i', dir]));
  const started = new Client(command, args, { cwd: folder ? folder.uri.fsPath : undefined }, {
    log: text => output.append(text),
    onNotify: (method, params) => {
      if (method === 'textDocument/publishDiagnostics') show(params);
      else if (method === 'window/logMessage') output.appendLine(params.message);
    },
    onEnd: error => {
      if (client === started) client = null;
      if (error && error.code === 'ENOENT' && !warnedMissing) {
        warnedMissing = true;
        vscode.window.showWarningMessage('Hago: cannot run "' + command + '". Set hago.path to the hago binary.');
      } else if (error) {
        output.appendLine(String(error.message));
      }
    },
  });
  try {
    await started.ask('initialize', { processId: process.pid, rootUri: folder ? folder.uri.toString() : null, capabilities: {} });
  } catch (e) {
    return;
  }
  client = started;
  client.notify('initialized', {});
  vscode.workspace.textDocuments.forEach(opened);
}

async function restart() {
  const old = client;
  client = null;
  warnedMissing = false;
  diagnostics.clear();
  if (old) await old.stop();
  await start();
}

function show({ uri, diagnostics: found }) {
  diagnostics.set(vscode.Uri.parse(uri), found.map(p => {
    const d = new vscode.Diagnostic(rangeOf(p.range), p.message, p.severity - 1);
    d.source = p.source;
    return d;
  }));
}

function deactivate() {
  return client ? client.stop() : undefined;
}

module.exports = { activate, deactivate };
