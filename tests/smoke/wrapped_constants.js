const seen = [], note = (...x) => seen.push(x.map(String).join(" "));
const tried = (f, ...x) => { try { return f(...x); } catch (e) { return e.name; } };
let runs = 0;
function wrapper(exports, early) {
  "use strict";
  exports.area = area; exports.kind = kind; exports.steps = steps; exports.later = later; exports.nested = nested; exports.write = write; exports.old = old; exports.looped = looped; exports.held = held; exports.lets = lets; exports.shape = shape;
  if (early) note("early", tried(area, 2), tried(kind), tried(() => [...steps()]), tried(nested), tried(write), tried(old), tried(looped), tried(held), tried(lets), tried(shape));
  const run = ++runs;
  const N = 64, NAME = "wide", HALF = N / 2, COUNTED = run * 10, NONE = undefined, TABLE = { a: run };
  var OLD = 7, SET; let LET = 8, moving = 1; const { TAKEN } = { TAKEN: run + 0.5 };
  SET = run; moving += run;
  function area(x) { return x * N + HALF + COUNTED + 0 * NAME.length; }
  function kind() { return typeof NAME + typeof COUNTED + typeof NONE + typeof OLD + TABLE.a; }
  function* steps() { yield N; yield COUNTED; yield TAKEN; }
  async function later() { await null; return N + COUNTED; }
  function nested() { const inner = (x) => { function deep() { return x + COUNTED + N; } return deep() + OLD; }; return [inner(1), inner(2)].join(); }
  function write() { try { COUNTED = 1; } catch (e) { return e.name + COUNTED; } }
  function old() { return OLD + (OLD === undefined ? 0 : 1) + String(SET); }
  function looped() { let s = 0; for (let i = 0; i < 5; i++) s += i * COUNTED + (i === N ? 1 : 0); return s; }
  function held() { return moving + LET + TAKEN; }
  function lets() { return LET * 2; }
  function shape() { class A { side = COUNTED; get area() { return this.side * N; } } return new A().area; }
  return exports;
}
const calls = (e) => note(e.area(1), e.kind(), [...e.steps()], e.nested(), e.write(), e.old(), e.looped(), e.held(), e.lets(), e.shape(), e.area(1), e.nested());
const a = wrapper({}, false); calls(a);
const b = wrapper({}, true); calls(b); calls(a);
const c = wrapper({}, false); calls(c); calls(b); calls(a);
function cyclic(exports, other) { exports.read = read; other(exports); const SIZE = 5, OWN = Math.sqrt(16); function read() { return SIZE + OWN; } return exports; }
note(tried(cyclic({}, (e) => note(tried(e.read))).read), tried(cyclic({}, () => 0).read));
const parts = []; for (let i = 0; i < 4; i++) parts.push(cyclic({}, i === 2 ? (e) => note("two", tried(e.read)) : () => 0));
note(parts.map((p) => p.read()));
function counter(from) { const api = { next, start }; const FIRST = from * 2; let at = FIRST; function next() { return ++at - FIRST; } function start() { return FIRST; } return api; }
const counters = [1, 2, 3].map(counter); for (const x of counters) x.next();
note(counters.map((x) => [x.next(), x.start()].join("/")));
function evals(s) { const out = { get }; const K = 3; var V = 4; eval(s); function get() { return K + V; } return out; }
note(evals("V = 9").get(), evals("").get(), evals("V = undefined").get());
function branches(x) { const out = { get }; if (x) { var V = 4; } const K = 2; function get() { return V + K; } return out; }
note(branches(0).get(), branches(1).get(), branches(0).get());
function blocks(n) { const all = []; for (let i = 0; i < n; i++) { all.push(get); const each = i * 3, FIXED = 7; function get() { return each + FIXED; } } return all; }
note(blocks(4).map((f) => f()));
function throwing(x) { const out = {}; try { fill(out, get); const K = x(); function get() { return K; } } catch (e) { note(e.message); } return out; }
function fill(out, f) { out.f = f; }
note(tried(throwing(() => { throw new Error("stop"); }).f), tried(throwing(() => 6).f), tried(throwing(() => { throw new Error("again"); }).f));
function self(n) { const out = { down }; const STEP = n; function down(x) { return x <= 0 ? STEP : down(x - 1) + STEP; } return out; }
note(self(1).down(3), self(2).down(3), new (function () { this.f = f; const Q = 5; function f() { return new.target ? 1 : Q; } })().f());
function sorted(list) { const o = { compare }; const SIGN = -1; function compare(a, b) { return (a - b) * SIGN; } return list.sort(o.compare); }
note(sorted([1, 3, 2]), sorted([5, 6]));
function big() { const o = { get }; const B = 12n, S = Symbol.iterator, L = "x".repeat(100), Z = -0, Q = NaN; function get() { return [B * 2n, typeof S, L.length, 1 / Z, Q]; } return o; }
note(big().get(), big().get());
function summed(exports, early) {
  exports.total = total; exports.first = first; exports.each = each;
  if (early) note("early", tried(total, 3), tried(each));
  const N = 4, STEP = N * 2 + early, NAME = "ab";
  const once = total(2), all = first();
  function total(x) { let s = 0; for (let i = 0; i < N; i++) s += x * STEP + inner(i); return s; }
  function inner(i) { let s = NAME; while (s.length < N) s += i; return s.length; }
  function first() { let s = ""; do { s += NAME + STEP; } while (s.length < N * 3); return s; }
  function each() { const out = []; for (const x of NAME) { for (let i = 0; i < N; i += 2) out.push(() => x + i + STEP); } return out.map((f) => f()).join(); }
  return [once, all, total(1), each()];
}
for (const early of [0, 1, 0, 2]) { const e = {}; note(summed(e, early)); note(e.total(5), e.first(), e.each()); }
function restarts(n) { const out = []; again(n); const LIMIT = 3; out.push(count(n)); again(n); function count(x) { let s = 0; for (let i = 0; i < LIMIT; i++) s += x; return s; } function again(x) { for (let i = 0; i < 2; i++) out.push(tried(count, x + i)); } return out; }
note(restarts(1), restarts(5));
Promise.all([a, b, c].map((e) => e.later())).then((x) => { note(x); console.log(seen.join("\n")); });
