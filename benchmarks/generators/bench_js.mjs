function* single(n) {
  for (let i = 0; i < n; i++) yield i % 97;
}
function* dispatch(n) {
  for (let i = 0; i < n; i += 8) {
    yield i % 97;
    yield (i + 1) % 97;
    yield (i + 2) % 97;
    yield (i + 3) % 97;
    yield (i + 4) % 97;
    yield (i + 5) % 97;
    yield (i + 6) % 97;
    yield (i + 7) % 97;
  }
}
function* live_state(n, seed) {
  let a = seed, b = seed + 1;
  const c = seed + 2, d = seed + 3, e = seed + 4;
  const f = seed + 5, g = seed + 6, h = seed + 7;
  for (let i = 0; i < n; i++) {
    yield (a + b + c + d + e + f + g + h) % 97;
    a++;
    b += 2;
  }
}
function* nested(n) {
  for (let outer = 0; outer < n / 24; outer++) {
    for (let inner = 0; inner < 96; inner++) {
      if ((outer + inner) % 2 === 0 && inner % 4 < 2)
        yield (outer * 13 + inner) % 97;
    }
  }
}
const [name, warmups, samples] = process.argv.slice(2);
const generator = { single, dispatch, live_state, nested }[name];
function consume() {
  let total = 0;
  for (let batch = 0; batch < 24; batch++) {
    for (const value of generator(60_000, batch)) total += value;
  }
  return total;
}
for (let i = 0; i < Number(warmups); i++) consume();
for (let i = 0; i < Number(samples); i++) {
  const start = process.hrtime.bigint();
  const checksum = consume();
  const ns = Number(process.hrtime.bigint() - start);
  console.log(JSON.stringify({ ns, checksum }));
}
