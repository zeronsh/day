const log = (...a) => console.log(a.map((x) => (typeof x === "string" ? x : JSON.stringify(x))).join(" "));
const attempt = (f) => { try { return f(); } catch (e) { return e instanceof Error ? e.name : "threw " + e; } };
function* nested(d) { if (d > 0) { yield* nested(d - 1); yield d; yield* nested(d - 1); } }
log([...nested(4)].join(""));
let total = 0; for (const v of nested(10)) total += v; log(total);
function* deep(n) { if (n) yield* deep(n - 1); yield n; } log([...deep(200)].length);
function* pair() { const a = yield 1; const b = yield a + 1; return a + b; }
let g = pair(); log(g.next(9), g.next(10), g.next(20), g.next());
for (const v of (function* () { for (const x of pair()) yield x; })()) log("v", v);
function* thrower() { yield 1; throw "boom"; }
log(attempt(() => { for (const v of thrower()) log(v); }));
let [a, b, ...rest] = (function* () { yield 1; yield 2; yield 3; yield 4; })(); log(a, b, rest);
log(attempt(() => { const [x, y] = thrower(); }));
[a, b] = (function* () { try { yield "p"; yield "q"; yield "r"; } finally { log("closed"); } })(); log(a, b);
[a, b = "dflt"] = (function* () { yield 1; })(); log(a, b);
function* guarded() { try { yield 1; yield 2; } finally { yield "f1"; log("cleanup"); } }
g = guarded(); log(g.next(), g.return("r"), g.next(), g.next());
g = guarded(); log(g.next(), attempt(() => { const r = g.throw("t"); log(r); g.next(); }), g.next());
outer: for (let i = 0; i < 2; i++) for (const v of guarded()) { log(i, v); continue outer; }
function* swallow() { while (true) { try { yield 1; } catch (e) { log("caught", e); } } }
g = swallow(); g.next(); log(g.throw(1), g.throw(2), g.return(3));
const custom = { [Symbol.iterator]() { return { next(v) { log("next", v === undefined ? "none" : v); return { get done() { log("done"); return false; }, get value() { log("value"); return "val"; } }; }, return(v) { log("return", v); return { value: "rv", done: true }; }, throw(v) { log("throw", v); return { value: "tv", done: true }; } }; } };
function* delegate() { const r = yield* custom; log("r", r); return "end"; }
g = delegate(); let step = g.next("a"); log(Object.keys(step)); log(step.value); g.next("b"); log(g.throw("c"));
g = delegate(); g.next(); log(g.return("d"), g.next());
for (const v of delegate()) { log(v); break; }
const noThrow = { [Symbol.iterator]() { return { next: () => ({ value: 1, done: false }), return() { log("closed"); return {}; } }; } };
g = (function* () { yield* noThrow; })(); g.next(); log(attempt(() => g.throw("x")), g.next());
g = (function* () { yield attempt(() => g.next()); yield attempt(() => g.return()); })(); log(g.next(), g.next(), g.next());
log(attempt(() => pair.prototype.next.call({})), attempt(() => new pair()), Object.getPrototypeOf(pair()) === pair.prototype);
pair.prototype = null; log(Object.getPrototypeOf(pair()) === Object.getPrototypeOf(function* () {}).prototype);
function* defaults(x = (() => { throw "early"; })()) { yield x; } log(attempt(() => defaults()));
function* registers(a, b) { let c = a + b, d = "s" + c, e = [c], f = { d }; for (let i = 0; i < 3; i++) { const k = i * c; e.push(yield k + d); } return { a, b, c, d, e, f }; }
g = registers(1, 2); g.next(); g.next("x"); g.next("y"); log(g.next("z"));
function* closures() { const fs = []; for (let i = 0; i < 3; i++) { fs.push(() => i); yield i; } yield fs.map((f) => f()); } log([...closures()]);
function* args() { arguments[0] = 5; yield arguments.length; yield* arguments; } log([...args(1, 2, 3)]);
class C { #x = 3; *each() { for (let i = 0; i < this.#x; i++) yield super.toString().length + i; } static *s() { yield this.name; } } log([...new C().each()], [...C.s()]);
const next = pair.prototype; g = (function* () { let i = 0; while (i < 3) yield i++; })();
const proto = Object.getPrototypeOf(Object.getPrototypeOf(g)); const original = proto.next;
proto.next = function (v) { log("patched"); return original.call(this, v); }; log([...g]); proto.next = original;
g = pair(); g.next = () => ({ value: "own", done: true }); log([...g]);
function* recursive(n) { if (n === 0) return; const it = recursive(n - 1); it.next(); yield n; } log(recursive(1000).next());
const overflow = () => { function* f() { yield* f(); } return attempt(() => f().next()); }; log(overflow());
const loop = () => { function* f() { for (const v of f()) yield v; } return attempt(() => f().next()); }; log(loop());
log([...(function* () { yield* "héllo"; })()].join("|"), Math.max(...(function* () { yield 3; yield 8; })()));
