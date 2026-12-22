function counter(step) {
  let n = 0;
  return () => (n += step);
}

function compose(f, g) {
  return (x) => f(g(x));
}

function main() {
  const a = counter(1);
  const b = counter(3);
  let sum = 0;
  for (let i = 0; i < 2600000; i++) sum += a() - (b() & 3);
  const add = (n) => (x) => x + n;
  const both = compose(add(5), add(7));
  for (let i = 0; i < 1100000; i++) sum += both(i) & 1;
  for (let i = 0; i < 400000; i++) {
    const make = () => i + sum;
    sum = make() & 0xffffff;
  }
  return sum;
}

const expected = 15717104;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
