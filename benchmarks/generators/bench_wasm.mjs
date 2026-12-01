import { readFileSync } from "node:fs";

const [file, warmup, samples] = process.argv.slice(2);
const module = new WebAssembly.Module(readFileSync(file));
const imports = {};
for (const { module: namespace, name, kind } of WebAssembly.Module.imports(module)) {
  if (namespace !== "host" || kind !== "function") {
    throw new Error(`Unexpected import ${namespace}.${name} (${kind})`);
  }
  imports[namespace] ??= {};
  imports[namespace][name] = () => {
    throw new Error(`Unexpected host I/O during benchmark: ${name}`);
  };
}
const { lo_entry } = new WebAssembly.Instance(module, imports).exports;
for (let i = 0; i < Number(warmup); i++) lo_entry();
for (let i = 0; i < Number(samples); i++) {
  const start = process.hrtime.bigint();
  const checksum = lo_entry();
  const ns = Number(process.hrtime.bigint() - start);
  console.log(JSON.stringify({ ns, checksum }));
}
