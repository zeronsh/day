function* range(n) {
  for (let i = 0; i < n; i++) yield i;
}

function main() {
  const values = Array.from({ length: 1000 }, (_, i) => i);
  let sum = 0;
  for (let round = 0; round < 400; round++) {
    sum += values.values().map((x) => x + round).filter((x) => x % 3 === 0).reduce((a, b) => a + b, 0);
    sum += values.values().drop(10).take(900).toArray().length;
    sum += range(300).map((x) => x * 2).some((x) => x === 598) ? 1 : 0;
    for (const [i, v] of values.entries()) sum += i ^ v;
    sum += values.values().flatMap((x) => (x % 50 === 0 ? [x, 1] : [])).toArray().length;
  }
  return sum;
}

const expected = 93576866;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
