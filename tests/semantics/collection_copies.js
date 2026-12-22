const show = (c) => c instanceof Map ? [...c].map(([k, v]) => String(k) + "=" + String(v)).join() : [...c].map(String).join();
const m = new Map([[1, "a"], ["two", "b"], [NaN, "c"], [-0, "d"]]);
const copy = new Map(m);
copy.set(5, "e").delete(1);
console.log(show(m), "|", show(copy), m.size, copy.size, copy.get(NaN), copy.has("two"));
const s = new Set([3, 1, 2, "x", "long string that is not short at all"]);
s.delete(1);
const t = new Set(s);
t.add(1); s.add(9);
console.log(show(s), "|", show(t), t.size, t.has("long string that " + "is not short at all"));
s.delete(3);
console.log(show(new Set(s)), show(new Set(new Set())), show(new Map(new Map())));
const it = m.entries(); it.next();
console.log(show(new Map(it)), JSON.stringify(it.next()), show(new Set(m.keys())), show(new Set(m.values())), show(new Set(s.values())), show(new Set(m)).length);
const used = s.values(); console.log(show(new Set(used)), JSON.stringify(used.next()), show(new Set(used)) === "");
class Loud extends Set { add(v) { return super.add(v + "!"); } }
console.log(show(new Loud(s)));
class Quiet extends Map {}
const q = new Quiet(m); console.log(q instanceof Quiet, show(q));
const own = new Set([1, 2]); own[Symbol.iterator] = function* () { yield 7; }; console.log(show(new Set(own)));
const log = [];
const live = new Set([1, 2, 3, 4]);
live.forEach(function (v, k, c) {
  log.push(v + ":" + (k === v) + ":" + (c === live) + ":" + this.tag);
  if (v === 1) { live.delete(2); live.add(5); }
  if (v === 3 && log.length < 4) { live.delete(3); live.add(3); live.delete(1); }
  if (log.length > 20) throw new Error("runaway");
}, { tag: "t" });
console.log(log.join(" "), show(live));
const moving = new Map([[1, 1]]); const seen = [];
moving.forEach((v, k) => { seen.push(k); moving.delete(k); if (k < 40) moving.set(k + 1, v); });
console.log(seen.length, moving.size);
const cleared = new Map([[1, 1], [2, 2], [3, 3]]); const order = [];
cleared.forEach((v, k) => { order.push(k); if (k === 2) { cleared.clear(); cleared.set(9, 9); } });
console.log(order.join(), show(cleared));
const run = (f) => { try { return f(); } catch (e) { return e.name + ":" + e.message; } };
const boom = new Map([[1, 1], [2, 2]]);
for (let i = 0; i < 3; i++) console.log(run(() => boom.forEach((v, k) => { if (k === 2) throw new Error("stop"); boom.set(k + 10, v); })), boom.size);
boom.clear(); console.log(boom.size, run(() => boom.forEach(1)).split(":")[0], run(() => Map.prototype.forEach.call(new Set(), () => {})).split(":")[0]);
let args = 0; m.forEach(function () { args += arguments.length; }); console.log(args);
new Set([5]).forEach((a, b, c, d) => console.log(a, b, c.size, d));
[3].forEach(Set.prototype.delete, live); new Set([4]).forEach(live.delete, live); console.log(show(live));
console.log([1, 1, "k", "k", 1.5, NaN, undefined, {}, 10n].map((x) => { const z = new Set([1, "k", 1.5, NaN, undefined, 10n]); return [z.delete(x), z.delete(x), z.size].join(); }).join(" "));
let big = new Set(); for (let i = 0; i < 5000; i++) big.add(i); for (let i = 0; i < 4990; i++) if (!big.delete(i)) throw 0; console.log(show(big), show(new Set(big)));
console.log(/a(b)?|c/.exec("c").join(), /(?:x)/.exec("wx").index, /(z)|(y)/.exec("y").join(), "aXbX".split(/x/i).join());
Set.prototype[Symbol.iterator] = function* () { yield "patched"; }; console.log([...new Set(new Set([1]))].join());
