function main() {
  let seed = 42;
  const random = () => (seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff);
  const numbers = Array.from({ length: 20000 }, random);
  const records = Array.from({ length: 8000 }, (_, i) => ({ key: random() % 500, i }));
  let check = 0;
  for (let round = 0; round < 14; round++) {
    const a = numbers.slice().sort((x, y) => x - y);
    check += a[100] % 1000;
    const r = records.slice().sort((x, y) => x.key - y.key || y.i - x.i);
    check += r[4000].i;
    const s = numbers.slice(0, 4000).map(String).sort();
    check += s[10].length;
    const sorted = a.toSorted((x, y) => y - x);
    check += sorted[0] & 255;
  }
  return check;
}

const expected = 115864;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
