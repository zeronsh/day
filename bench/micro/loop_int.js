function main() {
  let sum = 0;
  for (let i = 0; i < 12000000; i++) sum = (sum + (i ^ (i >> 3))) | 0;
  let steps = 0;
  for (let outer = 0; outer < 3000; outer++) {
    for (let inner = 0; inner < 1000; inner++) steps += inner & 1;
  }
  let countdown = 3000000;
  while (countdown > 0) countdown -= 1;
  return sum + steps + countdown;
}

const expected = -1815423520;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
