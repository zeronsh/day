class Vec {
  constructor(x, y, z) {
    this.x = x;
    this.y = y;
    this.z = z;
  }
  add(o) {
    return new Vec(this.x + o.x, this.y + o.y, this.z + o.z);
  }
}

function main() {
  let v = new Vec(0, 0, 0);
  const step = new Vec(1, 2, 3);
  let sum = 0;
  for (let i = 0; i < 900000; i++) {
    v = v.add(step);
    const literal = { a: i, b: v.x };
    const list = [i, literal.b];
    sum += list[1] - literal.a;
  }
  return sum + v.z;
}

const expected = 3600000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
