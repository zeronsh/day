let seed = 7;
const pick = n => (seed = (seed * 1103515245 + 12345) & 0x7fffffff, (seed >> 8) % n);
const pairs = [["a", "b"], ["中", "文"], ["a", "中"], ["a", "š"], ["ab", "乡慎"], ["😀", "😁"], ["é", "éb"], ["a", "慡"]];
const text = (pair, n) => {
  const units = [];
  while (units.length < n) for (const c of pair[pick(9) ? 0 : 1].split("")) units.push(c);
  return units.slice(0, n).join("");
};
const matches = (s, p, i) => {
  if (i < 0 || i + p.length > s.length) return false;
  for (let k = 0; k < p.length; k++) if (s.charCodeAt(i + k) !== p.charCodeAt(k)) return false;
  return true;
};
const first = (s, p, from) => {
  for (let i = from; i + p.length <= s.length; i++) if (matches(s, p, i)) return i;
  return -1;
};
const last = (s, p) => {
  for (let i = s.length - p.length; i >= 0; i--) if (matches(s, p, i)) return i;
  return -1;
};
const replaced = (s, p, t, all) => {
  const units = [];
  let i = 0;
  let done = false;
  while (i < s.length) {
    if (!done && matches(s, p, i)) {
      for (let k = 0; k < t.length; k++) units.push(t[k]);
      i += p.length;
      done = !all;
    } else units.push(s[i++]);
  }
  return units.join("");
};
const padded = (s, n, f, before) => {
  const units = [];
  for (let k = s.length; k < n; k++) units.push(f[(k - s.length) % f.length]);
  return before ? units.join("") + s : s + units.join("");
};
const same = (what, got, wanted, ...of) => {
  if (got !== wanted) throw new Error(what + " " + JSON.stringify([got, wanted, ...of]));
};
const sizes = [1, 5, 15, 16, 17, 31, 33, 64, 120, 257];
for (let round = 0; round < 1500; round++) {
  const pair = pairs[pick(8)];
  let s = text(pair, sizes[pick(10)]);
  if (pick(3) === 0) s = s.slice(pick(3));
  const w = 1 + pick(20);
  const at = pick(s.length + 1);
  let p = pick(3) ? s.slice(at, at + w) : text(pick(3) ? pair : pairs[pick(8)], w);
  if (p === "") p = "中";
  const t = pick(2) ? "-" : text(pairs[pick(8)], pick(18));
  const from = pick(s.length + 1);
  same("indexOf", s.indexOf(p), first(s, p, 0), s, p);
  same("indexOf from", s.indexOf(p, from), first(s, p, from), s, p, from);
  same("lastIndexOf", s.lastIndexOf(p), last(s, p), s, p);
  same("includes", s.includes(p), first(s, p, 0) >= 0, s, p);
  same("startsWith", s.startsWith(p, from), matches(s, p, from), s, p, from);
  same("endsWith", s.endsWith(p), matches(s, p, s.length - p.length), s, p);
  same("replace", s.replace(p, t), replaced(s, p, t, false), s, p, t);
  same("replace with a function", s.replace(p, () => t), replaced(s, p, t, false), s, p, t);
  same("replaceAll", s.replaceAll(p, t), replaced(s, p, t, true), s, p, t);
  same("split", s.split(p).join(t), replaced(s, p, t, true), s, p, t);
  same("padStart", s.padStart(from + 20, p), padded(s, from + 20, p, true), s, p, from);
  same("padEnd", s.padEnd(from + 20, p), padded(s, from + 20, p, false), s, p, from);
  const points = [...s];
  same("spread", points.join(""), s, s);
  same("count of points", points.length, Array.from(s).length, s);
  const held = { [p]: round };
  same("key", held[text([p, p], p.length)], round, p);
  same("key of JSON", JSON.parse(JSON.stringify(held))[p], round, p);
}
console.log("ok");
