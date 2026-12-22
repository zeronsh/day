function main() {
  let sum = 0;
  const words = Array.from({ length: 1000 }, (_, i) => "word" + ((i * 7919) % 1000));
  for (let round = 0; round < 700; round++) {
    const counts = {};
    for (let i = 0; i < words.length; i++) counts[words[i]] = (counts[words[i]] || 0) + i;
    for (const k in counts) sum += counts[k];
    for (let i = 0; i < words.length; i += 3) delete counts[words[i]];
    sum += Object.keys(counts).length;
    for (const [k, v] of Object.entries(counts)) sum += k.length + v;
    if ("word5" in counts) sum++;
    if (Object.hasOwn(counts, "word6")) sum++;
    sum += Object.values({ ...counts, extra: 1 }).length;
  }
  return sum;
}

const expected = 586664400;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
