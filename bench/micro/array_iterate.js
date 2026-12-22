function main() {
  const a = Array.from({ length: 1000 }, (_, i) => i);
  let sum = 0;
  for (let round = 0; round < 1400; round++) {
    for (const v of a) sum += v;
    for (let i = 0; i < a.length; i++) sum -= a[i];
    for (const [i, v] of a.entries()) sum += i === v ? 1 : 0;
    a.forEach((v) => {
      sum += v & 1;
    });
  }
  return sum;
}

const expected = 2100000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
