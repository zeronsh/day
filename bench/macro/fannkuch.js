function fannkuch(n) {
  const perm = [], source = [], count = [];
  for (let i = 0; i < n; i++) source[i] = i;
  let maxFlips = 0, checksum = 0, r = n, index = 0;
  while (true) {
    while (r !== 1) {
      count[r - 1] = r;
      r--;
    }
    for (let i = 0; i < n; i++) perm[i] = source[i];
    let flips = 0, first = perm[0];
    while (first !== 0) {
      for (let lo = 0, hi = first; lo < hi; lo++, hi--) {
        const t = perm[lo];
        perm[lo] = perm[hi];
        perm[hi] = t;
      }
      flips++;
      first = perm[0];
    }
    if (flips > maxFlips) maxFlips = flips;
    checksum += index % 2 === 0 ? flips : -flips;
    while (true) {
      if (r === n) return checksum + " " + maxFlips;
      const head = source[0];
      for (let i = 0; i < r; i++) source[i] = source[i + 1];
      source[r] = head;
      count[r]--;
      if (count[r] > 0) break;
      r++;
    }
    index++;
  }
}

function main() {
  return fannkuch(8) + " " + fannkuch(9);
}

const expected = "1616 22 8629 30";
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
