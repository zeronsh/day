const log = (...a) => console.log(a.map((x) => (typeof x === "string" ? x : JSON.stringify(x))).join(" "));
const caught = (f) => { try { f(); return "no error"; } catch (e) { return e.constructor.name + (e instanceof Error ? "" : ":" + e); } };

function* count(n) { for (let i = 0; i < n; i++) yield i; }
const closing = (n) => ({
  __proto__: Iterator.prototype, i: 0, closed: 0,
  next() { return this.i < n ? { value: this.i++, done: false } : { value: undefined, done: true }; },
  return() { this.closed++; return {}; },
});

const a = [10, 20, 30, 40];
log([...a.keys()], [...a.values()], [...a.entries()]);
log([...Array.prototype.entries.call({ length: 2, 0: "x" })]);
log([...new Uint8Array([1, 2, 300]).entries()]);
const it = a.values();
log(it.next(), Object.keys(it.next()), it[Symbol.toStringTag], it[Symbol.iterator]() === it);
const grow = [1]; const seen = [];
for (const x of grow.values()) { seen.push(x); if (x < 5) grow.push(x + 1); }
log(seen);
const done = [1].values(); done.next(); done.next();
log(done.next());

log(a.values().map((x, i) => x + i).filter((x) => x % 2 === 0).toArray());
log(count(10).drop(2).take(3).toArray(), count(3).take(Infinity).toArray());
log(count(3).flatMap((x) => [x, x * 10]).toArray());
log(count(5).reduce((p, c) => p + c), count(5).reduce((p, c) => p + c, 100));
log(count(5).some((x) => x > 3), count(5).every((x) => x > 3), count(5).find((x) => x > 3));
const each = []; count(3).forEach((x, i) => each.push([x, i])); log(each);
log(caught(() => count(0).reduce((p) => p)), caught(() => count(1).take(-1)), caught(() => count(1).take(NaN)), caught(() => count(1).map(1)));

let c = closing(5);
log(c.take(2).toArray(), c.closed, c.i);
c = closing(5); log(c.find((x) => x === 1), c.closed);
c = closing(5); log(caught(() => c.map(() => { throw 1; }).next()), c.closed);
c = closing(5); const m = c.map((x) => x); m.next(); log(m.return(), m.return(), m.next(), c.closed);
c = closing(5); const f = c.flatMap(() => closing(2)); f.next(); f.return(); log(c.closed);
let self; self = closing(5).map(() => self.next()); log(caught(() => self.next()));

log(Iterator.from({ next() { return { done: this.n > 2, value: this.n++ }; }, n: 0 }).toArray());
log(Iterator.from("a\u{1f600}b").toArray().length, Iterator.from(a.values()) instanceof Iterator);
log(caught(() => new Iterator()), caught(() => Iterator()), new (class extends Iterator {})() instanceof Iterator);
log(Iterator.prototype[Symbol.toStringTag], Iterator.prototype.constructor === Iterator);

const NativeLog = [];
if (typeof DisposableStack === "function") {
  const s = new DisposableStack();
  s.use({ [Symbol.dispose]() { NativeLog.push("use"); } });
  s.adopt(7, (v) => NativeLog.push("adopt" + v));
  s.defer(() => NativeLog.push("defer"));
  const t = s.move();
  NativeLog.push(s.disposed, t.disposed);
  t.dispose(); t.dispose();
  const u = new DisposableStack();
  u.defer(() => { throw 1; }); u.defer(() => { throw 2; }); u.defer(() => { throw 3; });
  try { u.dispose(); } catch (e) { NativeLog.push(e.constructor.name, e.error, e.suppressed.error, e.suppressed.suppressed); }
  NativeLog.push(caught(() => u.defer(() => 0)), caught(() => new DisposableStack().use({})));
}
log(NativeLog);

const all = typeof Iterator.zip === "function" && typeof Iterator.concat === "function";
if (all) {
  log(Iterator.concat([1, 2], new Set([3]), count(2)).toArray());
  log(Iterator.zip([[1, 2, 3], [4, 5]]).toArray(), Iterator.zip([[1, 2], [3]], { mode: "longest", padding: [0, 9] }).toArray());
  log(caught(() => Iterator.zip([[1, 2], [3]], { mode: "strict" }).toArray()));
  log(Iterator.zipKeyed({ a: [1, 2], b: [3, 4] }).toArray());
}
