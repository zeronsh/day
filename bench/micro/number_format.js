function main() {
  let n = 0;
  for (let i = 0; i < 340000; i++) {
    n += String(i).length + (i / 7).toString().length;
    n += (i * 1.1).toFixed(2).length + i.toString(16).length;
    n += parseInt("12" + (i & 255), 10) + parseFloat("3.25e" + (i & 7));
    n += Number("0.5") + +("" + i);
    if (Number.isInteger(n) && !isNaN(n)) n |= 0;
  }
  return n;
}

const expected = 1775585412;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
