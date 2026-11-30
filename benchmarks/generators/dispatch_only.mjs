import { readFileSync } from "node:fs";

const [file, sitesArg, warmupsArg, samplesArg] = process.argv.slice(2);
const sites = Number(sitesArg);
const resumes = 60_000;
const generators = 24;
const length = (resumes + 1) * generators;
const { instance } = await WebAssembly.instantiate(readFileSync(file));
const { memory, __heap_base, run_dispatch } = instance.exports;
const address = __heap_base.value;
const extra = address + length - memory.buffer.byteLength;
if (extra > 0) memory.grow(Math.ceil(extra / 65_536));
const trace = new Uint8Array(memory.buffer, address, length);
let expected = 0;
for (let i = 0; i < length; i++) {
  const index = i % (resumes + 1);
  trace[i] = index === 0 ? 0 : (index - 1) % sites + 1;
  expected = (Math.imul(expected, 33) + trace[i] + 1) | 0;
}

for (let i = 0; i < Number(warmupsArg) + Number(samplesArg); i++) {
  const start = process.hrtime.bigint();
  const checksum = run_dispatch(address, length);
  const ns = Number(process.hrtime.bigint() - start);
  if (checksum !== expected) throw new Error(`Expected ${expected}, got ${checksum}`);
  if (i >= Number(warmupsArg)) console.log(JSON.stringify({ ns, checksum }));
}
