class Shape {
  static created = 0;
  #id;
  constructor(name) {
    this.name = name;
    this.#id = Shape.created++;
  }
  get id() {
    return this.#id;
  }
  area() {
    return 0;
  }
  describe() {
    return this.area() + this.#id * 0;
  }
}
class Rect extends Shape {
  scale = 1;
  constructor(w, h) {
    super("rect");
    this.w = w;
    this.h = h;
  }
  area() {
    return this.w * this.h * this.scale;
  }
}
class Square extends Rect {
  constructor(s) {
    super(s, s);
  }
  set side(s) {
    this.w = this.h = s;
  }
  area() {
    return super.area() + 1;
  }
}

function main() {
  let sum = 0;
  for (let i = 0; i < 210000; i++) {
    const r = new Rect(i & 15, 2);
    const s = new Square(i & 7);
    s.side = 3;
    sum += r.describe() + s.describe() + (s.id - r.id);
    if (s instanceof Rect) sum++;
  }
  return sum + Shape.created;
}

const expected = 6090000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
