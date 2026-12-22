function gcd(a, b) {
  while (b !== 0) {
    const r = a % b;
    a = b;
    b = r;
  }
  return a;
}

function collatz(n) {
  let steps = 0;
  while (n !== 1) {
    n = (n & 1) === 0 ? n >> 1 : (n * 3 + 1) >>> 0;
    steps++;
  }
  return steps;
}

function xorshift(count) {
  let x = 123456789;
  for (let i = 0; i < count; i++) {
    x ^= x << 13;
    x ^= x >>> 17;
    x ^= x << 5;
  }
  return x >>> 0;
}

function main() {
  let total = 0;
  for (let i = 1; i < 60000; i++) total += collatz(i);
  for (let i = 1; i < 1700; i++) for (let j = 1; j < 200; j++) total += gcd(i * 7, j * 11);
  return total + xorshift(2400000);
}

const expected = 1096484037;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
