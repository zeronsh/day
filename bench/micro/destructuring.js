function swap([a, b]) {
  return [b, a];
}
function norm({ x, y = 2, ...others }) {
  return x * x + y * y + others.z;
}

function main() {
  let pair = [1, 2];
  let sum = 0;
  let a = 1, b = 2;
  for (let i = 0; i < 260000; i++) {
    pair = swap(pair);
    [a, b] = [b, a + (i & 1)];
    sum += norm({ x: i & 7, z: 1 }) + pair[0];
    const { p: { q }, r: [first, , third] } = { p: { q: i }, r: [1, 2, 3] };
    sum += (q & 3) + first + third;
  }
  return sum + a + b;
}

const expected = 7800003;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
