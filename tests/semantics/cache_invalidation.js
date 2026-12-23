const out = [];
const keys = f => Reflect.ownKeys(f).filter(k => k !== "caller" && k !== "arguments").join();
const get = o => o.v;
const repeat = (f, n = 50) => { let r; for (let i = 0; i < n; i++) r = f(); return r; };
class A { get g() { return "ga"; } m() { return "am"; } }
class B extends A {}
class C extends B {}
const c = new C();
const callM = o => o.m(), readG = o => o.g;
out.push(repeat(() => callM(c)), repeat(() => readG(c)));
B.prototype.m = () => "bm"; out.push(callM(c));
C.prototype.m = () => "cm"; out.push(callM(c));
delete C.prototype.m; out.push(callM(c));
delete B.prototype.m; out.push(callM(c));
Object.defineProperty(A.prototype, "g", { get: () => "new" }); out.push(readG(c));
Object.setPrototypeOf(B.prototype, { m: () => "swapped", g: 1 }); out.push(callM(c), readG(c));
c.m = () => "own"; out.push(callM(c)); delete c.m; out.push(callM(c));
const p = { v: 1 }, q = Object.create(p), r = Object.create(q);
out.push(repeat(() => get(r))); p.v = 2; out.push(get(r)); q.v = 3; out.push(get(r)); delete q.v; out.push(get(r)); delete p.v; out.push(String(get(r)));
Object.prototype.v = "root"; out.push(get(r)); delete Object.prototype.v; out.push(String(get(r)));
const store = (o, x) => { o.s = x; return o.s; };
const base = {}; const mk = () => Object.create(base);
out.push(repeat(() => store(mk(), 1)));
Object.defineProperty(base, "s", { set(x) { this.hidden = x; }, get() { return "acc" + this.hidden; }, configurable: true }); out.push(store(mk(), 2));
Object.defineProperty(base, "s", { value: "ro", writable: false }); out.push(store(mk(), 3));
delete base.s; out.push(store(mk(), 4));
const frozen = Object.freeze({ s: 0, v: 5 }); out.push(store(frozen, 9), get(frozen));
const ne = Object.preventExtensions({ v: 6 }); out.push(String(store(ne, 9)), get(ne));
const plain = { v: 1 }; const same = { v: 1 }; repeat(() => get(plain));
Object.defineProperty(same, "v", { get: () => "getter" }); out.push(get(same), get(plain));
const big = {}; for (let i = 0; i < 300; i++) big["k" + i] = i;
big.v = "big"; out.push(repeat(() => get(big))); delete big.v; out.push(String(get(big))); big.v = "again"; out.push(get(big));
for (let i = 0; i < 300; i++) if (i % 3) delete big["k" + i];
for (let i = 0; i < 50; i++) big["n" + i] = -i; out.push(get(big), big.k299 === undefined, big.k297, big.n49);
globalThis.gv = 1; const readGv = () => gv; out.push(repeat(readGv)); gv = 2; out.push(readGv());
Object.defineProperty(globalThis, "gv", { get: () => "gacc", configurable: true }); out.push(readGv());
Object.defineProperty(globalThis, "gv", { value: 7, writable: false, configurable: true }); out.push(readGv()); gv = 8; out.push(readGv());
delete globalThis.gv; try { readGv(); } catch (e) { out.push(e.name); } globalThis.gv = 9; out.push(readGv());
function F() {} const len = f => f.length, name = f => f.name; out.push(repeat(() => len(F)), name(F)); Object.defineProperty(F, "name", { value: "G" }); out.push(name(F)); delete F.length; out.push(len(F)); F.length = 5; out.push(len(F));
Object.defineProperty(F, "length", { value: 6 }); out.push(len(F), keys(F));
out.push(keys(function f(a, b) {}), keys(() => {}), keys(class { static s() {} }), keys(Math.max), keys(F.bind()));
let stale = 0;
const readBack = () => gone, writeBack = x => { gone = x; };
for (let n = 0; n < 80; n++) {
  globalThis.gone = 1; readBack(); writeBack(2); delete globalThis.gone;
  try { readBack(); } catch { stale += 0; }
  for (let j = 0; j < n % 23; j++) ({ j });
  globalThis.gone = n;
  for (let j = 0; j < n % 29; j++) [j];
  if (readBack() !== n) stale++;
  writeBack(n + 1);
  if (globalThis.gone !== n + 1) stale++;
  delete globalThis.gone;
}
out.push(stale);
console.log(out.join("\n"));
