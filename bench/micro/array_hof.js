function main() {
  const people = Array.from({ length: 2000 }, (_, i) => ({ id: i, age: (i * 37) % 90, active: i % 3 === 0 }));
  let out = 0;
  for (let round = 0; round < 750; round++) {
    out += people
      .filter((p) => p.active)
      .map((p) => p.age + round)
      .reduce((a, b) => a + b, 0);
    out += people.findIndex((p) => p.id === 1500);
    out += people.some((p) => p.age > 200) ? 1 : 0;
    out += people.every((p) => p.id >= 0) ? 1 : 0;
    out += people.flatMap((p) => (p.age > 80 ? [p.id, p.age] : [])).length;
  }
  return out;
}

const expected = 210497625;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
