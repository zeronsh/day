function* range(n) {
  for (let i = 0; i < n; i++) yield i;
}
function* take(it, n) {
  for (const v of it) {
    if (n-- <= 0) return;
    yield v;
  }
}
function* nested(depth) {
  if (depth > 0) {
    yield* nested(depth - 1);
    yield depth;
  }
}

function main() {
  let sum = 0;
  for (const v of range(4000000)) sum += v;
  for (let i = 0; i < 1400; i++) for (const v of take(range(1e9), 500)) sum += v;
  for (let i = 0; i < 28000; i++) for (const v of nested(8)) sum += v;
  const it = range(1);
  sum += it.next().value + (it.next().done ? 1 : 0);
  return sum;
}

const expected = 8000173658001;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
