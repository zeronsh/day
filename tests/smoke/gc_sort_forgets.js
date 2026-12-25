let bad = 0, seed = 1;
const next = (n) => (seed = seed * 48271 % 2147483647) % n;
const keep = [];
const make = (n) => { for (let i = 0; i < n; i++) keep[i & 1023] = [i, { i }]; };
const old = Array.from({ length: 64 }, () => [[1, 2], [3], [], [4]]);
make(60000);
for (let round = 0; round < 4000; round++) {
  const a = old[round & 63];
  for (let i = 0; i < 4; i++) a[i] = [i, round];
  const drop = next(3), much = next(8) === 0 ? next(4000) : next(60);
  a.sort((x, y) => { for (let i = 0; i < 4; i++) a[i] = 0; make(much); return next(3) - 1; });
  make(next(40));
  if (a.length !== 4) bad++;
  for (const e of a) if (e.length !== 2 || e[1] !== round || !(e[0] < 4)) bad++;
  const b = old[(round + 40) & 63]; for (const e of b) if (typeof e === "object" && round > 80 && !(e[1] > round - 65 && e[1] < round)) bad++;
}
console.log(bad);
