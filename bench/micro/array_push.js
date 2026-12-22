function main() {
  let total = 0;
  for (let round = 0; round < 80; round++) {
    const a = [];
    for (let i = 0; i < 50000; i++) a.push(i);
    const b = [];
    for (let i = 0; i < 25000; i++) b[i] = i;
    while (a.length > 10000) total += a.pop() & 1;
    total += a.length + b.length;
  }
  return total;
}

const expected = 4400000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
