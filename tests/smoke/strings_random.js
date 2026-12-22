let seed = 12345;
const rnd = n => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) % n;
const parts = ["a", "b", "ab", "é", "ÿ", "€", "😀", "\ud800", "\udc00", "ß", "Σ", "İ", " ", "\n", "0", "17", "$&", "$$", "$1", "xyz".repeat(20), "0123456789".repeat(9), "日本語", ""];
let h = 0;
const mix = v => {
  if (typeof v === "string") { h = (h * 31 + v.length) | 0; for (let i = 0; i < v.length; i++) h = (h * 33 + v.charCodeAt(i)) | 0; }
  else if (Array.isArray(v)) { h = (h * 37 + v.length) | 0; for (const x of v) mix(x); }
  else mix(String(v));
};
const pool = parts.slice();
const pick = () => pool[rnd(pool.length)];
const log = [];
const ops = {
  concat: (s, t) => s + t, prepend: (s, t) => t + s, slice: s => s.slice(rnd(40) - 20, rnd(400) - 100),
  substring: s => s.substring(rnd(60), rnd(200)), indexOf: (s, t) => s.indexOf(t, rnd(20)), lastIndexOf: (s, t) => s.lastIndexOf(t, rnd(300)),
  includes: (s, t) => s.includes(t), startsWith: (s, t) => s.startsWith(t, rnd(4)), endsWith: (s, t) => s.endsWith(t),
  split: (s, t) => s.split(t, rnd(3) ? undefined : 5), replace: (s, t) => s.replace(t, pick()), replaceAll: (s, t) => s.replaceAll(t, "[$&|$$|$`|$']".slice(0, rnd(12))),
  replaceFn: (s, t) => s.replaceAll(t, (m, i) => m + i), lower: s => s.toLowerCase(), upper: s => s.toUpperCase(), trim: s => s.trim(),
  padStart: (s, t) => s.padStart(rnd(120), t), padEnd: (s, t) => s.padEnd(rnd(120), t), repeat: s => s.repeat(rnd(4)), at: s => s.at(rnd(30) - 15),
  codePointAt: s => s.codePointAt(rnd(30)), nfd: s => s.normalize("NFD"), nfkc: s => s.normalize("NFKC"), wellFormed: s => s.toWellFormed() + s.isWellFormed(),
  spread: s => [...s], compare: (s, t) => (s < t) + "" + (s === t) + (s > t), key: (s, t) => { const o = {}; o[s] = 1; o[t] = 2; return Object.keys(o); },
  number: s => Number(s), parse: s => parseInt(s) + parseFloat(s), map: (s, t) => new Map([[s, 1], [t, 2]]).get(t + ""),
};
const names = Object.keys(ops);
for (let i = 0; i < 20000; i++) {
  const s = pick(), t = pick(), name = names[rnd(names.length)];
  if (s.length + t.length > 3000) continue;
  if ((name === "replaceAll" || name === "replaceFn") && s.length > 300) continue;
  const r = ops[name](s, t);
  if (typeof r === "string" && r.length > 5000) continue;
  mix(r);
  if (i % 500 === 0) log.push(name + ":" + h);
  if (typeof r === "string") { if (pool.length < 200) pool.push(r); else pool[parts.length + rnd(200 - parts.length)] = r; }
}
console.log(log.join("\n"));
let s = "";
for (let i = 0; i < 100000; i++) s += String.fromCharCode(97 + i % 26);
let p = "";
for (let i = 0; i < 100000; i++) p = String.fromCharCode(97 + i % 26) + p;
console.log(s.length, p.length, s[77777], p[77777], s === p, s.slice(99990), p.slice(0, 10), s.split("").reverse().join("") === p);
const base = "x".repeat(100) + "y";
const b1 = base + "1", b2 = b1 + "2", b3 = b1 + "3", b4 = b2 + "€", b5 = b2 + "4";
console.log(b1.slice(-3), b2.slice(-3), b3.slice(-3), b4.slice(-3), b5.slice(-3), b1.length, b2.length, b3.length, b4.length, b5.length);
