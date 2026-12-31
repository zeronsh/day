class P { constructor(x, y) { this.x = x; this.y = y; } getX() { return this.x; } getY() { return this.y; } }
class Q extends P { getY() { return -this.y; } }
class R extends P { constructor(x, y) { super(x, y); this.z = 1; } }
function S(x) { this.q = 1; this.x = x; }
S.prototype.getX = function () { return this.x; };
const out = [];
const times = (n, f) => { for (let i = 0; i < n; i++) out.push(f(i)); };
const x1 = (o) => o.getX(), x2 = (o) => o.getX(), x3 = (o) => o.getX(), x4 = (o) => o.getX(), x5 = (o) => o.getX();
const y1 = (o) => o.getY();
const p = new P(1, 2), q = new Q(3, 4), r = new R(5, 6), s = new S(7);
times(5, () => x1(p));
times(5, (i) => x1(i % 2 ? q : r));
times(5, (i) => y1(i % 2 ? p : q));
times(3, () => x1(p) + x1(r));
times(4, () => x2(s));
S.prototype.getX = function () { return "new"; };
times(4, () => x2(s));
S.prototype.getX = function () { return this.q; };
times(4, () => x2(s));
times(4, () => x3(p));
p.x = "text";
out.push(x3(p));
p.getX = () => 9;
out.push(x3(p));
delete p.getX;
out.push(x3(p));
Object.defineProperty(P.prototype, "getX", { get() { return () => "through a getter"; } });
out.push(x3(p), x3(q));
function T() {}
T.prototype.getX = function () { return this.none; };
const t = new T();
times(4, () => String(x4(t)));
t.none = 3;
times(4, () => x4(t));
Object.defineProperty(t, "none", { get() { return "computed"; } });
times(3, () => x4(t));
T.prototype.getX = 5;
try { x4(t); } catch (e) { out.push(e.message); }
function Wide() { for (let i = 0; i < 20; i++) this["f" + i] = i; }
Wide.prototype.getX = function () { return this.f19; };
const w = new Wide();
times(4, () => x5(w));
const made = (name) => {
  class M { constructor() { this.a = "a"; this.b = "b"; this.c = "c"; } }
  M.prototype.get = Function(`return this.${name}`);
  return new M();
};
let wrong = 0;
for (let i = 0; i < 3000; i++) {
  const name = "abc"[i % 3], o = made(name), ask = Function("o", "return o.get()");
  for (let j = 0; j < 4; j++) if (ask(o) !== name) wrong++;
  o.constructor.prototype.get = Function(`return this.${"bca"[i % 3]}`);
  for (let j = 0; j < 3; j++) if (ask(o) !== "bca"[i % 3]) wrong++;
}
out.push(wrong);
const kept = new P(1, 2), ask = (o) => o.getY();
let sum = 0;
for (let i = 0; i < 200000; i++) { sum += ask(kept); if (i % 1000 === 0) kept.y = { i }.i % 7; if (i % 50000 === 0) out.push([].concat(Array(5000).fill(i)).length); }
out.push(sum);
console.log(out.join(" "));
