let seed = 1;
const next = () => (seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff);
const kinds = {
  ints: () => next() - 0x40000000,
  doubles: () => (next() - 0x40000000) / 7,
  strings: () => "k" + next().toString(36),
  wide: () => "\u0416" + next().toString(36),
};
const hash = (a) => {
  let h = 0;
  for (let i = 0; i < a.length; i++) {
    const s = String(a[i]);
    let k = 7;
    for (let j = 0; j < s.length; j++) k = (Math.imul(k, 31) + s.charCodeAt(j)) | 0;
    h = (h + k) | 0;
  }
  return h;
};
const ordered = (a, before) => {
  for (let i = 1; i < a.length; i++) if (before(a[i], a[i - 1])) return false;
  return true;
};
const byString = (a, b) => String(a) < String(b);
const byNumber = (a, b) => a < b;
const kept = [];
for (const n of [39, 40, 600, 3000, 9000]) {
  for (const kind in kinds) {
    const source = Array.from({ length: n }, kinds[kind]);
    const h = hash(source);
    const plain = source.slice().sort();
    kept.push(new Array(n).fill(n));
    let ok = ordered(plain, byString) && hash(plain) === h;
    if (kind === "ints" || kind === "doubles") {
      const up = source.toSorted((a, b) => a - b);
      const down = source.slice().sort((a, b) => b - a);
      const typed = new Float64Array(source).sort();
      ok &&= ordered(up, byNumber) && hash(up) === h;
      ok &&= ordered(down, (a, b) => a > b) && hash(down) === h;
      ok &&= ordered(typed, byNumber) && hash(typed) === h;
    }
    kept.push(plain);
    console.log(n, kind, ok, hash(source) === h);
  }
}
console.log(kept.every((a, i) => (i % 2 ? ordered(a, byString) : a.every((v) => v === a.length))));
