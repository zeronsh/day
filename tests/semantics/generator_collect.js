function show(label, f) {
  let r;
  try { r = f(); } catch (e) { r = "threw " + (e instanceof Error ? e.constructor.name : String(e)); }
  console.log(label, JSON.stringify(r));
}
const log = [];
function* count(n) { for (let i = 0; i < n; i++) log.push(yield i); return "end"; }
function* nested(n) { yield "a"; yield* count(n); yield* [1, 2]; const r = yield* count(1); yield r; yield* { [Symbol.iterator]: () => ({ i: 0, next() { return { value: this.i, done: this.i++ > 1 }; } }) }; yield "z"; }
function* throwing(n) { try { for (let i = 0; i < n; i++) yield i; throw new RangeError("x"); } finally { log.push("finally"); } }
function* catching() { try { yield 1; throw 2; } catch (e) { yield e + 1; } finally { yield 4; } yield 5; }
function* early() { yield 1; return 9; yield 2; }
for (const n of [0, 1, 3, 40, 3000]) {
  show("spread " + n, () => { const a = [...count(n)]; return [a.length, a[0], a[n - 1], log.length, log.every((x) => x === undefined)]; });
  show("middle " + n, () => { const a = [-1, ...count(n), -2, ...count(2)]; return [a.length, a[1], a[n + 1]]; });
  show("nested " + n, () => { const a = [...nested(n)]; return [a.length, a.slice(0, 3), a.slice(-7)]; });
  show("from " + n, () => Array.from(count(n)).length);
  show("from map " + n, () => { const a = Array.from(count(n), (x, i) => x * i); return [a.length, a[n - 1]]; });
  show("rest " + n, () => { const [x, ...r] = count(n); return [x, r.length, r[0]]; });
  show("toArray " + n, () => count(n).toArray().length);
  show("call " + n, () => Math.max(...count(n), 7));
  show("typed " + n, () => { const a = new Float64Array(count(n)); return [a.length, a[n - 1]]; });
  show("set " + n, () => new Set(count(n)).size);
  show("partly " + n, () => { const g = count(n + 2); g.next(); const a = [...g]; return [a.length, a[0], g.next(), [...g]]; });
  show("throwing " + n, () => [...throwing(n)]);
}
show("log", () => log.filter((x) => x === "finally").length);
show("catching", () => [...catching()]);
show("early", () => [...early()]);
show("inside itself", () => { let g; const out = []; function* f() { yield 1; try { out.push([...g]); } catch (e) { out.push(e.constructor.name); } yield 2; try { g.next(); } catch (e) { out.push(e.constructor.name); } try { g.return(1); } catch (e) { out.push(e.constructor.name); } yield 3; } g = f(); return [[...g], out]; });
show("inside delegate", () => { let g; const out = []; function* inner() { yield 1; try { out.push([...g]); } catch (e) { out.push(e.constructor.name); } yield 2; } function* f() { yield 0; yield* inner(); yield 3; } g = f(); return [[...g], out]; });
show("recursive", () => { function* walk(d) { if (d === 0) return; yield d; yield* [...walk(d - 1)]; yield -d; } return [...walk(5)]; });
show("spread in spread", () => { function* f(d) { yield d; if (d > 0) yield [...f(d - 1), ...f(d - 1)].length; } return [...f(6)]; });
show("next replaced", () => { const p = Object.getPrototypeOf(count(1)); const a = count(2); a.next = () => ({ done: true }); const own = [...a]; const proto = Object.getPrototypeOf(Object.getPrototypeOf(p)); return [own, [...count(2)]]; });
show("holds", () => { function* f() { for (let i = 0; i < 2000; i++) { const o = { i, s: "v" + i }; yield o; if (o.i !== i) throw 1; } } const a = [...f()]; let s = 0; for (const o of a) s += o.i + o.s.length; return s; });
show("arguments", () => { function* f() { for (const x of arguments) yield x; yield arguments.length; } return [...f(1, 2, 3)]; });
show("wide", () => { function* f(a, b, c, d) { let e = a + b, g = c + d; for (let i = 0; i < 5; i++) { [a, b, c, d] = [b, c, d, a]; yield [a, b, c, d, e, g]; } } return [...f(1, 2, 3, 4)]; });
show("async inside", () => { async function* f() { yield 1; } function* h() { yield typeof f().next; } return [...h()]; });
