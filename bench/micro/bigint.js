function main() {
  let factorial = 1n;
  for (let i = 1n; i <= 3000n; i++) factorial *= i;
  let a = 0n, b = 1n;
  for (let i = 0; i < 40000; i++) [a, b] = [b, a + b];
  let r = 1n, base = 3n, e = (1n << 256n) - 189n;
  const m = (1n << 255n) - 19n;
  while (e > 0n) {
    if (e & 1n) r = (r * base) % m;
    base = (base * base) % m;
    e >>= 1n;
  }
  let small = 0n;
  for (let i = 0; i < 2500000; i++) small = (small * 31n + 7n) & 0xffffffffn;
  let hash = 0;
  const digits = factorial.toString() + a.toString() + r.toString(16) + small + BigInt("0x" + b.toString(16)) / 12345678901234567890n;
  for (let i = 0; i < digits.length; i++) hash = (Math.imul(hash, 31) + digits.charCodeAt(i)) | 0;
  return hash;
}

const expected = 2077404114;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
