function main() {
  const p = { x: 1, y: 2, z: 3, w: 4 };
  let sum = 0;
  for (let i = 0; i < 5700000; i++) {
    p.x = p.y + 1;
    p.y = p.z ^ (i & 7);
    p.z = p.w;
    p.w = p.x & 1023;
    sum += p.x + p.w;
  }
  return sum;
}

const expected = 5841960480;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
