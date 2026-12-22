function main() {
  const objects = [];
  for (let i = 0; i < 64; i++) {
    const o = {};
    for (let j = 0; j < i % 16; j++) o["pad" + i + "_" + j] = j;
    o.value = i;
    o["tag" + i] = i;
    o.count = 0;
    objects.push(o);
  }
  let sum = 0;
  for (let i = 0; i < 9500000; i++) {
    const o = objects[i & 63];
    sum += o.value;
    o.count = i;
  }
  for (const o of objects) sum += o.count;
  return sum;
}

const expected = 907247408;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
