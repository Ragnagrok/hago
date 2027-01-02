# Hago in an editor

`hago lsp` speaks the [Language Server Protocol](https://microsoft.github.io/language-server-protocol/) on its
input and output. Any editor that has a client for it can show the errors of what is being typed, the type
of a name and its comment, go to where it is defined, complete what is being written, add a missing import or
signature, lay out a file as `hago fmt` does, and show its outline. There is nothing else to install: it is the same
`hago` that compiles. `hago lsp -i DIR` looks for modules in another directory too, as the other commands.

**VS Code:** the extension in [`vscode`](vscode/README.md), which has the highlighting too.

**Neovim** (0.11 or later), in `init.lua`:

```lua
vim.filetype.add({ extension = { hgo = 'hago' } })
vim.lsp.config('hago', { cmd = { 'hago', 'lsp' }, filetypes = { 'hago' }, root_markers = { 'go.mod', '.git' } })
vim.lsp.enable('hago')
```

**Helix**, in `languages.toml`:

```toml
[language-server.hago]
command = "hago"
args = ["lsp"]

[[language]]
name = "hago"
scope = "source.hago"
file-types = ["hgo"]
roots = ["go.mod"]
comment-token = "--"
indent = { tab-width = 2, unit = "  " }
language-servers = ["hago"]
```

**Emacs** (29 or later), with Eglot:

```elisp
(define-derived-mode hago-mode prog-mode "Hago" (setq-local comment-start "-- "))
(add-to-list 'auto-mode-alist '("\\.hgo\\'" . hago-mode))
(with-eval-after-load 'eglot (add-to-list 'eglot-server-programs '(hago-mode . ("hago" "lsp"))))
(add-hook 'hago-mode-hook #'eglot-ensure)
```

`test/session.py` is a session of an editor with the server, and `test/extension.js` one of the VS Code
extension; `./check.sh` runs both.
