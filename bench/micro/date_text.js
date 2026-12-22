function main() {
  let acc = 0;
  for (let i = 0; i < 60000; i++) {
    const text = new Date(1.4e12 + i * 7654321).toISOString();
    const back = new Date(text);
    acc = (acc + back.getTime() / 1000 + Date.parse("Sat, 0" + (1 + i % 9) + " Jan 2000 08:00:00 GMT") / 1000 + text.length) % 1000000007;
  }
  return Math.round(acc);
}

const expected = 99750563;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
