function main() {
  let check = 0;
  const queue = [];
  for (let i = 0; i < 550000; i++) {
    queue.push(i);
    if (queue.length > 64) check += queue.shift();
  }
  for (let i = 0; i < 150000; i++) {
    const a = [1, 2, 3, 4, 5, 6, 7, 8];
    a.unshift(i);
    a.splice(2, 3, i, i + 1);
    const b = a.slice(1, 6).concat([9, 10], a);
    b.reverse();
    check += b[0] + b.length + b.indexOf(10) + (b.includes(i) ? 1 : 0);
  }
  return check;
}

const expected = 151219327073;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
