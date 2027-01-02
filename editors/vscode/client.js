// The Language Server Protocol, as much as Hago's extension needs: messages
// over the input and output of a process. Apart from extension.js, which
// needs VS Code, so that it can be tried with plain node.
'use strict';

const { spawn } = require('child_process');

class Client {
  // onNotify(method, params) has what the server says on its own, onEnd(error)
  // that it is no longer there, and log(text) what it writes on its errors.
  constructor(command, args, options, { onNotify, onEnd, log }) {
    this.waiting = new Map();
    this.last = 0;
    this.buffer = Buffer.alloc(0);
    this.ended = false;
    this.onNotify = onNotify;
    this.process = spawn(command, args, { ...options, stdio: ['pipe', 'pipe', 'pipe'] });
    const end = error => {
      if (this.ended) return;
      this.ended = true;
      for (const { reject } of this.waiting.values()) reject(error || new Error('hago lsp ended'));
      this.waiting.clear();
      onEnd(error);
    };
    this.process.on('error', end);
    this.process.on('exit', () => end(null));
    // writing to one that ended is not an error of its own
    this.process.stdin.on('error', () => {});
    this.process.stderr.on('data', d => log(d.toString()));
    this.process.stdout.on('data', d => this.read(d));
  }

  read(data) {
    this.buffer = Buffer.concat([this.buffer, data]);
    for (;;) {
      const end = this.buffer.indexOf('\r\n\r\n');
      if (end < 0) return;
      const size = /content-length:\s*(\d+)/i.exec(this.buffer.toString('ascii', 0, end));
      const from = end + 4;
      const to = from + (size ? parseInt(size[1], 10) : 0);
      if (this.buffer.length < to) return;
      const text = this.buffer.toString('utf8', from, to);
      this.buffer = this.buffer.subarray(to);
      if (text) this.take(JSON.parse(text));
    }
  }

  take(message) {
    if (message.method !== undefined) {
      this.onNotify(message.method, message.params);
      return;
    }
    const asked = this.waiting.get(message.id);
    if (!asked) return;
    this.waiting.delete(message.id);
    if (message.error) asked.reject(new Error(message.error.message));
    else asked.resolve(message.result);
  }

  send(message) {
    if (this.ended) return;
    const body = Buffer.from(JSON.stringify({ jsonrpc: '2.0', ...message }), 'utf8');
    this.process.stdin.write('Content-Length: ' + body.length + '\r\n\r\n');
    this.process.stdin.write(body);
  }

  notify(method, params) {
    this.send({ method, params });
  }

  ask(method, params) {
    if (this.ended) return Promise.reject(new Error('hago lsp ended'));
    const id = ++this.last;
    return new Promise((resolve, reject) => {
      this.waiting.set(id, { resolve, reject });
      this.send({ id, method, params });
    });
  }

  // Asks it to end, and ends it if it does not in two seconds.
  async stop() {
    if (this.ended) return;
    const late = setTimeout(() => this.process.kill(), 2000);
    try {
      await this.ask('shutdown', null);
      this.notify('exit', null);
    } catch (e) { /* it ended before */ }
    this.process.once('exit', () => clearTimeout(late));
  }
}

module.exports = { Client };
