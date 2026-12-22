const show = (v) => typeof v === "bigint" ? v + "n" : Object.is(v, -0) ? "-0" : String(v);
const values = [0, -0, 1, -1, 3, 1.5, -2.5, 2147483647, -2147483648, 46341, 1e308, -Infinity, NaN, "7", "x", null, undefined, true, 5n, { valueOf: () => 4 }];
const plain = (f) => { try { return show(f()); } catch (e) { return e.name; } };
function right(a, b, c) { let t = a * b; const s = c + t; return [t, s]; }
function left(a, b, c) { let t = a * b; const s = t + c; return [t, s]; }
const times = (a, b) => a * b, plus = (a, b) => a + b;
let checked = 0;
for (let round = 0; round < 3; round++) {
  for (const a of values) for (const b of values) for (const c of [0, -0, 0.5, 2147483647, "s", 2n, null]) {
    const both = [plain(() => right(a, b, c).map(show).join()), plain(() => left(a, b, c).map(show).join())];
    const t = plain(() => show(times(a, b)));
    let want;
    try { const p = times(a, b); want = [plain(() => [p, plus(c, p)].map(show).join()), plain(() => [p, plus(p, c)].map(show).join())]; } catch (e) { want = [e.name, e.name]; }
    if (both.join("|") !== want.join("|")) throw new Error([a, b, c].map(String) + ": " + both + " wanted " + want + " " + t);
    checked++;
  }
}
console.log("multiply and add", checked);

const fractions = [];
for (const x of [1, 2, 3, -3, 0, -0, 7.5, 2147483647, -2147483648, "8", null, undefined]) {
  const held = (x + 0.5) * 3;
  fractions.push([x / 2, x / 1024, x / 2147483648, x / 0.5, 1 / x, 9 - (x + 0.25), 9 / (x + 0.25), held / 7, held - 1.5, 1.5 + held].map(show).join());
}
console.log(fractions.join("\n"));

function lengths(list) {
  const seen = [];
  for (let i = 0; i < list.length; i++) { seen.push(i + "/" + list.length); if (i === 1 && Array.isArray(list) && list.length < 6) list.push("more"); }
  return seen.join();
}
const reads = [];
const odd = { get length() { reads.push("read"); return 2; } };
const text = "ab" + String.fromCharCode(0x3b1) + "c";
for (let round = 0; round < 40; round++) {
  const out = [lengths([1, 2, 3]), lengths(text), lengths(new Uint8Array(2)), lengths(odd), lengths({ length: "3" }), lengths({ length: 1.5 }), lengths(new String("xy")), lengths([]), lengths(5)];
  if (round === 0 || round === 39) console.log(out.join(" "), reads.length);
}
try { lengths(null); } catch (e) { console.log(e.name); }
let steps = 0;
for (let i = { valueOf: () => 0 }; i < [1, 2].length; i++) steps++;
for (let i = 0.5; i < [1, 2, 3].length; i++) steps++;
for (let i = -1n; i < [1, 2].length; i++) steps++;
console.log(steps);

const calls = [];
function three(a, b, c) { return [a, b, c].map(show).join(); }
function none() { return arguments.length; }
class Shape { constructor(n) { this.n = n; } }
const bound = three.bind(null, "b");
for (let round = 0; round < 3; round++) {
  for (const f of [three, none, bound, Math.max, (a) => a, three, function (a, b) { return this === undefined || this === globalThis; }]) calls.push(f(1), f(1, 2), f(1, 2, 3, 4), f());
}
console.log(calls.join(" "));
for (const f of [Shape, three, 1, null, Shape]) { try { console.log(f(1)); } catch (e) { console.log(e.name); } }
function deep(n) { return n === 0 ? 0 : 1 + deep(n - 1); }
let overflowed = 0;
for (let round = 0; round < 3; round++) { try { deep(1e7); } catch (e) { overflowed += e instanceof RangeError ? 1 : 0; } }
console.log(deep(5000), overflowed);

{
  const plus = (x) => x + -0 + "s", over = (x) => x / 4 + "s", less = (x) => x * 0.3 - "2", under = (x) => "2" - x * 0.5, big = (x) => x * 0.5 + 1n;
  const attempt = (f) => { try { return f(); } catch (e) { return e.name; } };
  for (const x of [NaN, 1, 1.5, "3", []]) console.log("text and bigint constants", plus(x), over(x), less(x), under(x), attempt(() => big(x)));
}
