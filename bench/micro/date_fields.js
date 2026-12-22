function main() {
  let acc = 0;
  for (let i = 0; i < 60000; i++) {
    const d = new Date(2015 + i % 9, i % 12, 1 + i % 28, 12, i % 60, i & 31);
    acc += d.getFullYear() + d.getMonth() + d.getDate() + d.getHours() + d.getMinutes() + d.getSeconds() + d.getDay();
    d.setDate(d.getDate() + 1);
    acc += d.getMonth();
    const u = new Date(i * 86399000);
    acc += u.getUTCDate() + u.getUTCMinutes() + (u.getTime() > d.getTime() ? 1 : 0);
  }
  return acc;
}

const expected = 129049488;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
