class Counter {
  constructor() {
    this.count = 0;
  }
  increment(by) {
    this.count += by;
    return this;
  }
  get() {
    return this.count;
  }
}

function main() {
  const c = new Counter();
  const o = {
    total: 0,
    add(a, b) {
      this.total = (this.total + a * b) | 0;
    },
  };
  for (let i = 0; i < 1800000; i++) {
    c.increment(1).increment(2);
    o.add(i, c.get());
  }
  return o.total + c.get();
}

const expected = -901058944;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
