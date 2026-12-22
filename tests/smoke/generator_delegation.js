const log = (...a) => console.log(...a);
const attempt = (f) => { try { return f(); } catch (e) { return e instanceof Error ? e.name : "threw " + String(e); } };
const show = (r) => (r && typeof r === "object" ? r.value + "/" + r.done : r);

function* leaf(n) {
  try { for (let i = 0; i < n; i++) { const got = yield i; if (got !== undefined) log("leaf got", got); } return "leaf done"; }
  catch (e) { log("leaf caught", e); yield "after catch"; return "recovered"; }
  finally { log("leaf finally"); }
}
function* wrap(depth, make) {
  try { const r = depth ? yield* wrap(depth - 1, make) : yield* make(); log("level", depth, r); return r + depth; }
  finally { log("unwind", depth); }
}

for (const depth of [0, 1, 4]) {
  log("== drain", depth);
  const g = wrap(depth, () => leaf(2));
  log(show(g.next()), show(g.next("a")), show(g.next("b")), show(g.next()));
  log("== throw", depth);
  const t = wrap(depth, () => leaf(3));
  t.next();
  log(show(t.throw("boom")), show(t.next()), show(t.next()));
  log("== return", depth);
  const r = wrap(depth, () => leaf(3));
  r.next();
  log(show(r.return("early")), show(r.next()));
  log("== uncaught in leaf", depth);
  const u = wrap(depth, function* () { yield 1; yield 2; throw "leaf error"; });
  log(show(u.next()), show(u.next()), attempt(() => u.next()), show(u.next()));
}

log("== for-of, spread, destructuring");
const seen = [];
for (const v of wrap(2, () => leaf(3))) seen.push(v);
log(seen, [...wrap(1, () => leaf(2))]);
const [first] = wrap(2, () => leaf(5));
log(first);
for (const v of wrap(1, () => leaf(5))) { if (v === 1) break; }

log("== catch in the middle");
function* middle() {
  try { yield* (function* () { yield 1; throw "inner"; })(); } catch (e) { log("middle caught", e); yield* (function* () { yield 2; return 3; })(); }
  yield 4;
}
function* outer() { yield* middle(); return "end"; }
const m = outer();
log(show(m.next()), show(m.next()), show(m.next()), show(m.next()));

log("== re-entry");
let top, mid, low;
function* lowest() { yield 1; log(attempt(() => top.next()), attempt(() => mid.next()), attempt(() => low.next()), attempt(() => mid.return(1)), attempt(() => low.throw(1))); yield 2; }
function* mids() { yield* (low = lowest()); yield "mid"; }
function* tops() { yield* (mid = mids()); }
top = tops();
log(show(top.next()), show(top.next()), show(top.next()), show(top.next()));

log("== stepping an inner generator from outside");
let inner;
function* counting() { for (let i = 0; i < 5; i++) yield i; return "ret"; }
function* outside() { const r = yield* (inner = counting()); log("got", r); yield "tail"; }
const o = outside();
log(show(o.next()), show(inner.next()), show(o.next()), show(inner.return("cut")), show(o.next()), show(o.next()));
const p = outside();
p.next();
log(attempt(() => inner.throw("away")), show(p.next()), show(p.next()));

log("== shared delegate");
const shared = counting();
function* sharing(name) { const r = yield* shared; log(name, r); }
const a = sharing("a"), b = sharing("b");
log(show(a.next()), show(b.next()), show(a.next()), show(b.next()), show(a.next()), show(b.next()), show(a.next()));

log("== patched next");
const proto = Object.getPrototypeOf(counting.prototype);
const original = proto.next;
const patched = outside();
log(show(patched.next()));
let calls = 0;
proto.next = function (v) { calls++; return original.call(this, v); };
log(show(original.call(patched)), calls);
const fresh = outside();
log(show(fresh.next()), show(fresh.next()), calls);
proto.next = original;
function* own() { const it = counting(); it.next = () => ({ value: "own", done: false }); yield* it; }
const w = own();
log(show(w.next()), show(w.next()));

log("== deep");
function* deep(n) { if (n) { yield* deep(n - 1); yield n; } }
let sum = 0;
for (const v of deep(300)) sum += v;
log(sum);
function* thrower(n) { if (n) yield* thrower(n - 1); else { yield 0; throw "deep"; } }
const d = thrower(200);
d.next();
log(attempt(() => d.next()), show(d.next()));

log("== arguments and garbage");
function* boxes(n) { if (n) yield* boxes(n - 1); for (let i = 0; i < 20; i++) yield { n, i, s: "x" + i }; }
let total = 0;
for (let r = 0; r < 20; r++) for (const x of boxes(6)) total += x.n * x.i + x.s.length;
log(total);
