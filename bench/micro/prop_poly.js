function area(shape) {
  return shape.w * shape.h + shape.id;
}

function main() {
  const shapes = [
    { w: 1, h: 2, id: 0 },
    { id: 1, w: 3, h: 4 },
    { h: 5, id: 2, w: 6 },
    { name: "d", h: 7, w: 8, id: 3 },
  ];
  let sum = 0;
  for (let i = 0; i < 5500000; i++) {
    const s = shapes[i & 3];
    sum += area(s);
    s.id = i & 15;
  }
  return sum;
}

const expected = 178749952;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
