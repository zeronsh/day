const log = [];
const out = (...xs) => log.push(xs.map((x) => (Object.is(x, -0) ? "-0" : typeof x === "bigint" ? x + "n" : String(x))).join(" "));
function posts(x) { let a = x, b = x; const c = a++, d = b--; out(c, a, d, b); a = a++; b = b--; out(a, b); return a; }
for (const x of [0, -0, 1.5, 2147483647, -2147483648, NaN, Infinity, "7", "q", null, undefined, true, 5n, -1n, [], { valueOf: () => 3 }, { valueOf: () => 9n }]) posts(x);
for (const x of [Symbol("s"), { valueOf() { throw new Error("no") } }]) try { posts(x); } catch (e) { out(e.name, e.message); }
function members() {
  const o = { n: 1, m: 2.5, b: 7n, s: "4", get g() { return this.n; }, set g(v) { this.n = v * 10; } };
  out(o.n++, o.n, o.m--, o.m, o.b++, o.b, o.s++, o.s, o.g++, o.g);
  const a = [1, 2, 3];
  let i = 0;
  out(a[i++], a[i++]++, a[1], i, a[--i]--, a[1], a[i = 2], i);
  out(a[i--] + i, a[i] = i++, a, i);
}
members();
function order(x) {
  out(x + (x = 5), x, x++ + x, x, x + x++, x, ++x + x, x + ++x, x);
  out((x = 2) * x, (x += 3) - 1, (x = 9) & 1, x - (x -= 4), --x === 4, x, 4 === (x = 4), x);
  const o = [[1, 2], [3, 4]];
  let k = o;
  out(k[(k = 1)], k);
  let q = [5, 6];
  out(q[q = 1], q);
}
order(1);
function conditions() {
  let n = 3, turns = 0, c;
  while (--n >= 0) turns++;
  while (n++) turns += 10;
  do turns += 100; while (--n > -2);
  out(n, turns);
  const s = "abc";
  let p = 0, seen = "";
  while ((c = s[p++]) !== undefined) seen += c;
  out(seen, c, p);
  const re = /\w(\d)/g;
  let m, all = "";
  while ((m = re.exec("a1b2c3"))) all += m[1];
  while (m = re.exec("a1b2c3")) all += m[1];
  while ((m = re.exec("a1b2c3")) !== null) all += m[0];
  out(all, m);
  if (c = 0) out("wrong");
  if ((c = NaN) !== NaN) out("nan");
  if (!(c = "")) out("empty", typeof c);
  if (!(c = { a: 1 })) out("wrong"); else out(c.a);
  switch (n = 4) { case n--: out("same", n); break; default: out("wrong"); }
  out((c = 1, c = 2) === 2, c, (n += 1.5) > 4, n);
}
conditions();
function captured() { let i = 0; const get = () => i; out(i++, get(), ++i === 2, get(), (i = 7) > 6, get()); }
captured();
function fixed() { const k = 1; try { if (++k) out("wrong"); } catch (e) { out(e.name); } try { if ((k = 2) > 1) out("wrong"); } catch (e) { out(e.name, k); } }
fixed();
function early() { try { if ((z = 1) === 1) out("wrong"); } catch (e) { out(e.name); } try { if (--z) out("wrong"); } catch (e) { out(e.name); } let z = 2; }
early();
function parameters(a, b) { arguments[0] = 9; if (--a === 8) out(arguments[0], a); if ((b = 3) === 3) out(arguments[1], b); return a++; }
out(parameters(1, 2));
function guarded(x) { try { if ((x = missing()) === 1) out("wrong"); } catch { out(x); } try { x = x++ + missing(); } catch { out(x); } }
guarded(11);
function* resumed() { let i = 0; if ((i = yield i++) === 4) out(yield ++i, i--, i); }
const it = resumed();
out(it.next().value, it.next(4).value, it.next("r").done);
class P { #n = 1; static #s = 5n; step() { return [this.#n++, this.#n--, ++this.#n, this.#n, P.#s++, P.#s].join(); } }
out(new P().step());
console.log(log.join("\n"));
