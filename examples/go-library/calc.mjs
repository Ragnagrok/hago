// The functions Calc.hgo exports, called from JavaScript.
import { readFile } from "node:fs/promises";
import { WASI } from "node:wasi";

const wasi = new WASI({ version: "preview1" });
const module = await WebAssembly.compile(await readFile("calc.wasm"));
const instance = await WebAssembly.instantiate(module, wasi.getImportObject());
wasi.initialize(instance);
const calc = instance.exports;
console.log(calc.Fact(10n), calc.Half(5), calc.Even(4n), calc.Even(3n));
calc.Hello();
