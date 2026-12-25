let seed = 11;
const pick = n => ((seed = Math.imul(seed, 1103515245) + 12345 | 0) >>> 8) % n;
const of = list => list[pick(list.length)];
const same = (made, wanted, ...of) => {
  if (made !== wanted || made.length !== wanted.length) throw new Error(JSON.stringify([made, wanted, of]).slice(0, 2000));
};
const expanded = (put, s, at, end) => {
  let out = "";
  for (let i = 0; i < put.length; i++) {
    const next = put[i + 1];
    if (put[i] !== "$" || !["$", "&", "`", "'"].includes(next)) { out += put[i]; continue; }
    out += next === "$" ? "$" : next === "&" ? s.slice(at, end) : next === "`" ? s.slice(0, at) : s.slice(end);
    i++;
  }
  return out;
};
const slow = (s, p, put, all) => {
  const parts = [];
  let done = 0;
  for (let at = 0; at + p.length <= s.length; ) {
    let k = 0;
    while (k < p.length && s.charCodeAt(at + k) === p.charCodeAt(k)) k++;
    if (k < p.length) { at++; continue; }
    parts.push(s.slice(done, at), put(at, at + p.length));
    done = at + p.length;
    if (!all) break;
    at += Math.max(p.length, 1);
  }
  parts.push(s.slice(done));
  return parts.join("");
};
const fills = ["x", "é", "ÿ", "中", "\u{1F600}", "a b "];
const wanteds = ["-", "ab", "中", "é-", "", "a pattern above sixteen units"];
const puts = ["$&", "[$&]", "$$", "$`|$'", "", "&amp;", "中$&", "$", "$1$x", "a$&b$$c$&d", "long ".repeat(20) + "$&", "é", "$".repeat(33), "中".repeat(600)];
for (let round = 0; round < 1500; round++) {
  const p = of(wanteds), gap = of([0, 1, 7, 16, 40, 1100]), count = gap > 40 ? pick(4) : of([0, 1, 2, 9, 63, 64, 65, 130]);
  let s = of(fills).repeat(pick(3));
  for (let i = 0; i < count; i++) s += (pick(2) ? p : "ab") + of(fills).repeat(pick(gap + 1));
  if (pick(3) === 0) s = s.slice(1);
  const put = of(puts), all = pick(2) === 0;
  if (count > 9 && put.length > 500) continue;
  const name = all ? "replaceAll" : "replace";
  same(s[name](p, put), slow(s, p, (at, end) => expanded(put, s, at, end), all), s, p, put);
  same(s[name](p, (x, at, whole) => x + at + put + (whole === s)), slow(s, p, at => p + at + put + "true", all), s, p, put);
  same(s[name](p, x => x.replaceAll(p, y => "<" + y + ">") + put), slow(s, p, () => slow(p, p, () => "<" + p + ">", true) + put, all), s, p, put);
}
const told = [];
const text = "a-b-".repeat(100);
for (const at of [1, 7, 397]) {
  try { text.replaceAll("-", (x, i) => { if (i === at) throw at; return i; }); } catch (e) { told.push(e); }
}
same(told.join(), "1,7,397");
const deep = n => "-".replaceAll("-", () => n ? deep(n - 1) : "end");
same(deep(50), "end");
const endless = () => "-".replaceAll("-", endless);
let failed;
try { endless(); } catch (e) { failed = e instanceof RangeError; }
same(String(failed), "true");
same("a-b".replaceAll("-", () => undefined) + "a-b".replaceAll("-", () => ({ toString: () => "中-" })), "aundefinedba中-b");
console.log("ok");
