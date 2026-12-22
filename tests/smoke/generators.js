const log = (...a) => console.log(a.map((x) => JSON.stringify(x)).join(" "));
function* g(a) { const b = yield a; try { const c = yield b * 2; log("c", c); } catch (e) { log("caught", e); yield "after"; } finally { log("fin"); } return "end"; }
let it = g(1); log(it.next("ignored"), it.next(5), it.next("C"), it.next()); it = g(1); it.next(); it.next(1); log(it.throw("err"), it.return("ret"), it.next());
function* inner() { try { const r = yield 1; log("r", r); return "inner"; } finally { log("inner fin"); } } function* outer() { const v = yield* inner(); yield v; yield* [7, 8]; } log([...outer()]); it = outer(); it.next(); log(it.return("x"));
function* inf() { let i = 0; while (true) yield i++; } for (const v of inf()) { if (v > 3) { log(v); break; } } const [a, b, c] = inf(); log(a, b, c);
const o = { *[Symbol.iterator]() { yield* "hi"; } }; log([...o], Array.from(o), new Map([[1, 2]]).size);
function* fib() { let [x, y] = [0, 1]; for (;;) { yield x; [x, y] = [y, x + y]; } } log(fib().take(10).toArray(), fib().filter((n) => n % 2).map((n) => n * n).drop(1).take(3).toArray(), fib().take(5).reduce((p, q) => p + q));
it = inf(); log(it[Symbol.iterator]() === it, typeof it.next, Object.prototype.toString.call(it)); it.return(); log(it.next());
function* early() { return 1; } log([...early()], early().next()); const gen = early(); try { gen.throw(new Error("t")); } catch (e) { log(e.message, gen.next()); }
function* self() { try { it2.next(); } catch (e) { yield e.name; } } const it2 = self(); log(it2.next());
function* args() { yield arguments.length; yield this === undefined; } log([...args(1, 2)][0]);
function* many() { let s = 0; for (let i = 0; i < 10000; i++) s += yield i; return s; } const m = many(); let r = m.next(); while (!r.done) r = m.next(1); log(r.value);
