const log = [];
const calls = [];
const say = (name, value) => (calls.push(name), value);
const obj = { valueOf() { calls.push("valueOf"); return 3; } };
function word(c) { return c >= 48 && c <= 57 || c >= 65 && c <= 90 || c === 95; }
function between(a, b, c, d) { return a < b && b < c && c < d; }
function rest(a, b) { const r = a < b && b < 10 && say("rest", { a }); return r; }
function either(a, b) { return a > b || b > 10 || say("either", null); }
function negated(a, b) { return !(a && b) && a !== b && !a || say("negated", 0); }
function mixed(a, b) { return (a < b || a in { 1: 1 }) && (b === 2 || b instanceof Object) || "none"; }
function nullish(a, b) { return (a < b && b < 5) ?? say("never", 1); }
function overwritten(x) { x = x > 1 && x < 5 && x * 2; return x; }
function reads(x) { let y = 3; y = y < x && x < y * 3 && y; return y; }
function counted() { let i = 0; const v = i++ < 1 && ++i > 1 && i++; return [v, i]; }
function argument(a) { return [a > 0 && a < 9 && a, a < 0 || a > 9 || a, String(a !== 1 && a !== 2 && a !== 3)].join(); }
function thrown(a) { let v = "before"; try { v = a < 5 && a < 4 && missing; } catch (e) { return [v, e.name]; } return [v]; }
function* yielded(a) { return a < 5 && a < 4 && (yield a) || a > 8 && a > 9 && (yield -a); }
async function awaited(a) { return a < 5 && a < 4 && await say("awaited", a); }
const long = Function("a", "return " + Array.from({ length: 200 }, (_, i) => `a !== ${i}`).join(" && "));
let text = "";
for (let c = 40; c < 130; c++) text += word(c) ? 1 : 0;
log.push(text, word(NaN), word("65"), word(obj), word(undefined));
for (const args of [[1, 2, 3, 4], [1, 2, 3, 3], [2, 1, 3, 4], [1, 3, 2, 4], ["a", "b", "c", "d"], [1n, 2, 3n, 4.5], [NaN, 1, 2, 3], [obj, 4, 5, 6]]) log.push(between(...args));
for (const [a, b] of [[1, 2], [2, 1], [1, 20], [0, 0], [1, 1], ["x", {}], [undefined, null], [obj, 4]]) {
  log.push(JSON.stringify([rest(a, b), either(a, b), negated(a, b), mixed(a, b), nullish(a, b)]) + calls.splice(0).join());
}
for (const x of [0, 2, 4, 5, 8, 20]) log.push([overwritten(x), reads(x), argument(x), thrown(x)].join(" "));
log.push(counted().join(), long(5), long(500));
for (const a of [1, 4.5, 7, 10]) { const it = yielded(a); const first = it.next(); log.push(JSON.stringify([first, it.next(first.value === 1 ? 0 : 6), it.next(7)])); }
Promise.all([awaited(1), awaited(4), awaited(9)]).then((v) => { log.push(v.join(), calls.join()); console.log(log.join("\n")); });
