function sum4(a, b, c, d) {
  return a + b + c + d;
}

function main() {
  const base = [1, 2, 3, 4, 5, 6, 7, 8];
  const options = { width: 10, height: 20, color: "red" };
  let total = 0;
  for (let i = 0; i < 200000; i++) {
    const list = [0, ...base, i, ...base];
    total += list.length + list[9];
    const merged = { ...options, height: i, extra: true };
    total += merged.width + merged.height;
    total += sum4(...[i, 1, 2, 3]) + Math.max(...base);
  }
  return total;
}

const expected = 60008100000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
