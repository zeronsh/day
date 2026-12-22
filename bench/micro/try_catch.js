function risky(i) {
  if (i % 8 === 0) throw new RangeError("bad " + i);
  return i;
}

function main() {
  let ok = 0, failed = 0, cleaned = 0;
  for (let i = 0; i < 1400000; i++) {
    try {
      ok += risky(i) & 1;
    } catch (e) {
      if (e instanceof RangeError) failed++;
      else throw e;
    } finally {
      cleaned++;
    }
  }
  return ok + failed * 3 + cleaned;
}

const expected = 2625000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
