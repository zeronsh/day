const show = (v) => JSON.stringify(v);
const texts = ["", "o", "oo", "foo bar", "a".repeat(40) + "o" + "b".repeat(40), "foo\u0100oo", "\u{1f600}o\u{1f600}", "o".repeat(33), "xo".repeat(100), "o".repeat(64)];
const makers = [() => "", () => "x", () => "longer than sixteen units", () => "\u0142", () => 12, () => null, () => undefined, (m) => m + m, (m, at) => at, (m, at, s) => s.length + s.slice(0, 20), () => "ab" + "cd".repeat(20)];
let sum = 0;
function mix(text) { for (let i = 0; i < text.length; i++) sum = (Math.imul(sum, 31) + text.charCodeAt(i)) | 0; }
for (const text of texts) for (const make of makers) for (const re of [/o/, /o/g, /o*/g, /(?:)/g, /(?:)/gu, /o/y, /o/gy, /[^o]/g]) {
  const out = text.replace(re, make);
  mix(out); mix(text.replace(re, (...a) => show(a)));
  if (text.length < 8 && re.source === "o") print(show(text), re.flags, show(out), re.lastIndex);
}
print(sum);
print("john smith, jane doe".replace(/(?<first>\w+) (?<last>\w+)/g, (...a) => { const g = a.at(-1); return g.last + " " + g.first + a.length; }));
print("abcabc".replace(/(a)|(b)|(c)/g, (m, a, b, c, at) => `[${a}${b}${c}${at}]`));
print("aXbX".replace(/x/gi, (m, at, s) => { "zz".replace(/z/g, () => "y"); return /b/.test(s) + RegExp.lastMatch; }));
const sliced = ("-".repeat(100) + "one two three").slice(100);
print(sliced.replace(/\w+/g, (w) => w[0].toUpperCase() + w.slice(1)));
const roped = "one " + "two ".repeat(30) + sliced;
print(roped.replace(/t\w+/g, (w) => w + "-" + roped.slice(0, 7) + "-".repeat(20)).length);
try { "abc".replace(/b/g, () => { throw new Error("out"); }); } catch (e) { print(e.message); }
try { "abc".replace(/./g, () => Symbol()); } catch (e) { print(e.name); }
const y = /b/y; y.lastIndex = 1;
print("abab".replace(y, () => "-"), y.lastIndex, "abab".replace(y, () => "-"), y.lastIndex);
const g = /a/g; g.lastIndex = 3;
print("aaaa".replace(g, () => { g.lastIndex = 2; return "b"; }), g.lastIndex);
function deep(n) { return "x".replace(/x/, () => n === 0 ? "end" : deep(n - 1)); }
print(deep(50));
let depth = 0;
function endless() { depth++; return "x".replace(/x/, endless); }
try { endless(); } catch (e) { print(e.name, depth > 100); }
let kept = [];
for (let i = 0; i < 3000; i++) kept.push("k1k2k3".replace(/\d/g, (d) => d + i + "|"));
print(kept[17], kept[2999], kept.length);
print("k".repeat(5000).replace(/k/g, (m, at) => at % 10).length, "p".replace(/p/, Math.max), "7,8".replace(/\d/g, String.fromCharCode));
print("a.b".replace(/\./, class { static x() {} }.x) , "a-b".replace(/-/g, print.bind ? (() => "+") : null));
