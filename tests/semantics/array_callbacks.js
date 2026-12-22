const log = (...v) => console.log(...v.map((x) => JSON.stringify(x) ?? String(x)));
const holes = [1, , 3, , 5];
for (const m of ["forEach", "map", "filter", "some", "every", "find", "findIndex"]) {
  const seen = [];
  const r = holes[m]((x, i, a) => { seen.push([x === undefined ? "u" : x, i, a === holes]); return m === "every"; });
  log(m, r, seen);
}
log(holes.reduce((a, x, i) => a + x * i), holes.reduce((a, x, i) => a + x * i, "s"));
log([, , 1, 2].reduce((a, b) => a + b), [7].reduce(() => 0), [7].reduce((a, b) => a - b, 1));
try { [].reduce((a) => a); } catch (e) { log(e.message); }
const grow = [1, 2, 3]; log(grow.map((x) => (grow.push(x), x * 2)), grow.length);
const shrink = [1, 2, 3, 4, 5, 6]; const s = []; shrink.forEach((x) => { s.push(x); shrink.pop(); }); log(s);
const cut = [1, 2, 3, 4]; log(cut.map((x, i) => { if (i === 1) cut.length = 0; return x; }).length);
const late = [1, 2, 3, 4]; log(late.map((x, i) => { if (i === 0) Object.defineProperty(late, 2, { get() { return "got"; } }); return x; }));
const bad = [1, 2, 3, 4]; Object.defineProperty(bad, 2, { get() { throw new Error("getter"); } });
for (const m of ["map", "find"]) try { log([1, 2, 3].concat(4)[m]((x, i, a) => { if (i === 0) Object.defineProperty(a, 1, { get() { throw new Error("late " + m); } }); return false; })); } catch (e) { log(e.message); }
Array.prototype[1] = "proto"; log([1, , 3].map((x) => x)); delete Array.prototype[1];
log([1, 2, 3].map(function () { return arguments.length + ":" + [].slice.call(arguments, 0, 2); }));
log([1, 2].map(function (a, b, c, d, e) { return [typeof d, typeof e, this.k]; }, { k: 9 }));
log([1, 2].map(function () { return typeof this; }), [1, 2].map(function () { "use strict"; return typeof this; }), [1].map(function () { return typeof this; }, 5));
log([0, "", "a", NaN, null, undefined, {}, 1n, 0n, Symbol.iterator, -0, 0.5].filter((x) => x).length);
log([3, 4].findIndex((x) => x), [3, 4].find((x) => "yes"), [3, 4].some((x) => 0.1), [3, 4].every((x) => ""));
log([1, 2, 3].filter((x) => { x = 9; return true; }), [1, 2, 3].find((x) => { x = 9; return true; }));
class Sub extends Array {} const sub = Sub.from([1, 2, 3]); log(sub.map((x) => x) instanceof Sub, sub.filter(Boolean) instanceof Sub);
const err = () => { try { [1, 2, 3].forEach((x) => { if (x === 2) throw new Error("at " + x); }); } catch (e) { return e.message; } }; log(err());
const nest = [1, 2, 3].map((x) => [4, 5].map((y) => [x, y].reduce((p, q) => p * q))); log(nest);
const over = (n) => [n].map((x) => over(x + 1)); try { over(0); } catch (e) { log(e instanceof RangeError); }
const big = Array.from({ length: 800 }, (_, i) => i); let live = big.map((x) => ({ x, pad: [x, String(x)] }));
for (let i = 0; i < 6; i++) live = live.map((o) => ({ x: o.x + 1, pad: o.pad.map((v) => v) })).filter((o) => o.x);
log(live.length, live[799].x, live[799].pad);
const out = [1, 2, 3].map(async (x) => { await null; return x * 2; }); Promise.all(out).then((v) => log("async", v));
Promise.all([1, 2].map(async (x) => { throw x; })).catch((e) => log("rejected", e));
function* gen() { yield [1, 2].map((x) => x + 1); yield* [3, 4].filter((x) => x > 3); } log([...gen()]);
(async () => { const r = []; for (const x of [1, 2]) r.push(await Promise.all([x, x].map(async (y) => { await 0; return [y].map((z) => z + 1)[0]; }))); log(r); })();
log([1, 2, 3].map((x) => eval("x * 2")), [1, 2].map(function f(x) { return x > 5 ? x : f.name; }));
const trace = (() => { const inner = () => new Error("t").stack; return [1].map(function outerCb() { return inner(); })[0]; })();
log(/inner[\s\S]*outerCb/.test(trace));
const self = [1, 2, 3]; self.forEach((x, i, a) => { a[i] = x * 10; }); log(self);
log(Array.prototype.map.call("abc", (c) => c + c), Array.prototype.filter.call({ length: 2, 0: "a", 1: "b" }, (x) => x === "b"));
log([[1, 2], [3]].map(([a, b = 0]) => a + b), [{ a: 1 }].map(({ a, ...r }) => [a, r]));
log([5, 6].map((...args) => args.length), [5, 6].reduce(function () { return arguments.length; }));
const once = [1, 2, 3]; let calls = 0; log(once.some((x) => { calls++; return x === 2; }), calls);
let f = (x) => { f = null; return x; }; log([1, 2].map((x) => (f ? f(x) : -x)));
