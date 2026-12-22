class Tree {
  constructor(left, right) {
    this.left = left;
    this.right = right;
  }
  count() {
    return this.left === null ? 1 : 1 + this.left.count() + this.right.count();
  }
}
function build(depth) {
  return depth === 0 ? new Tree(null, null) : new Tree(build(depth - 1), build(depth - 1));
}

function main() {
  const depth = 15;
  const keep = build(depth);
  let total = 0;
  for (let d = 4; d <= depth; d += 3) {
    const rounds = 1 << (depth - d + 2);
    for (let i = 0; i < rounds; i++) total += build(d).count();
  }
  return total + keep.count();
}

const expected = 1104751;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
