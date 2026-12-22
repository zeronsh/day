const log = (...a) => console.log(a.map((x) => JSON.stringify(x)).join(" "));
const [a, , b = 5, ...c] = [1, 2, undefined, 4, 5]; log(a, b, c);
const { x, y: { z = 3, ...rest } = {}, ["k" + 1]: k, ...others } = { x: 1, y: { q: 2 }, k1: "K", m: 1, n: 2 }; log(x, z, rest, k, others);
let p = 1, q = 2; [p, q] = [q, p]; log(p, q);
const obj = {}; [obj.a, obj["b"]] = [1, 2]; ({ c: obj.c, d: obj.d = 9 } = { c: 3 }); log(obj);
function f({ a = 1, b: [first] = [7] } = {}, [s] = "xyz") { return [a, first, s]; } log(f(), f({ a: 2, b: [3] }, "q"));
for (const { id, tags: [t] } of [{ id: 1, tags: ["a", "b"] }]) log(id, t);
const order = []; const src = { get a() { order.push("a"); }, get b() { order.push("b"); return 1; } };
const { a: aa = order.push("da"), b: bb = order.push("db") } = src; log(order);
let closed = 0; const it = { [Symbol.iterator]() { return { next: () => ({ value: 1, done: false }), return() { closed++; return {}; } }; } };
const [i1, i2] = it; log(i1, i2, closed); const [] = it; log(closed);
try { const { a } = null; } catch (e) { log(e.name); } try { const [a] = {}; } catch (e) { log(e.name); }
log([...[1, 2], ..."ab", ...new Set([3, 3])], { ...{ a: 1 }, ...null, ..."hi", b: 2 }); log((({ length }) => length)("four"));
const { [Symbol.iterator]: iter } = []; log(iter === Array.prototype.values);
