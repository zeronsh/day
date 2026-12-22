function main() {
  let length = 0;
  for (let round = 0; round < 26; round++) {
    let s = "";
    for (let i = 0; i < 60000; i++) s += "ab";
    length += s.length + s.charCodeAt(round * 7);
    let t = "";
    for (let i = 0; i < 40000; i++) t = t + i + ",";
    length += t.length + t.charCodeAt(t.length >> 1);
  }
  for (let i = 0; i < 900000; i++) {
    const key = "k" + (i & 1023);
    length += key.length;
  }
  return length;
}

const expected = 12599201;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
