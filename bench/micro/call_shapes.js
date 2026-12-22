function defaults(a, b = 2, c = a + b) {
  return a + b + c;
}
function rest(first, ...others) {
  return first + others.length;
}
function legacy() {
  let sum = 0;
  for (let i = 0; i < arguments.length; i++) sum += arguments[i];
  return sum;
}
function missing(a, b, c) {
  return c === undefined ? a : b;
}
function plain(a, b, c) {
  return this.base + a + b + c;
}

function main() {
  const self = { base: 1 };
  const bound = plain.bind(self, 1);
  const list = [1, 2, 3];
  let sum = 0;
  for (let i = 0; i < 340000; i++) {
    sum += defaults(i) + defaults(i, 1) + defaults(1, 2, 3);
    sum += rest(i, 1, 2, 3) + legacy(1, 2, i) + missing(i);
    sum += plain.call(self, 1, 2, 3) + plain.apply(self, list) + bound(2, 3);
    sum += rest(...list);
  }
  return sum;
}

const expected = 404613090000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
