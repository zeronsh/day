function main() {
  let acc = 0;
  for (let i = 1; i < 1000000; i++) {
    acc += Math.floor(i / 3) + Math.max(i & 15, 7) - Math.min(i, 9);
    acc += Math.sqrt(i) | 0;
    acc -= Math.abs(i - 250000);
    acc += Math.imul(i, 31) & 255;
    acc += Math.round(Math.sin(i) * 4) + Math.ceil(i / 7) + Math.trunc(i / 11);
  }
  return acc;
}

const expected = -28156442962;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
