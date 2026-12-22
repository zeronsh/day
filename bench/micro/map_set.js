function main() {
  let sum = 0;
  for (let round = 0; round < 28; round++) {
    const m = new Map();
    for (let i = 0; i < 20000; i++) m.set(i * 7, i);
    for (let i = 0; i < 20000; i++) sum += m.get(i * 7);
    for (const [k, v] of m) sum += k - v;
    const words = new Map();
    for (let i = 0; i < 20000; i++) {
      const w = "w" + (i % 500);
      words.set(w, (words.get(w) ?? 0) + 1);
    }
    sum += words.size;
    const s = new Set();
    for (let i = 0; i < 20000; i++) s.add(i & 4095);
    for (let i = 0; i < 20000; i++) if (s.has(i)) sum++;
    for (let i = 0; i < 4096; i += 2) s.delete(i);
    s.forEach((v) => (sum += v));
    const keys = Array.from({ length: 2000 }, (_, i) => ({ i }));
    const byObject = new WeakMap();
    for (const k of keys) byObject.set(k, k.i);
    for (const k of keys) sum += byObject.get(k);
  }
  return sum;
}

const expected = 39371581200;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
