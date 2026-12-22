var total = 0;
var table = [3, 1, 4, 1, 5, 9, 2, 6];
let index = 0;
const LIMIT = 7000000;

function step() {
  total = (total + table[index & 7]) | 0;
  index++;
}

function main() {
  while (index < LIMIT) step();
  for (let i = 0; i < LIMIT; i++) total += i & 1;
  return total + index;
}

const expected = 37625000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
