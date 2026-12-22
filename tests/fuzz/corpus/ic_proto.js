function get(o) { return o.v; }
function call(o) { return o.m(); }
const base = { v: 1, m() { return "base" + this.v; } };
const mid = Object.create(base), leaf = Object.create(mid);
for (let i = 0; i < 5; i++) P(get(leaf), call(leaf));
mid.v = 2; P(get(leaf), call(leaf));
delete mid.v; P(get(leaf), call(leaf));
base.v = 3; P(get(leaf), call(leaf));
Object.defineProperty(base, "v", { get() { return "acc" + (this === leaf); }, configurable: true }); P(get(leaf), get(mid), call(leaf));
Object.setPrototypeOf(mid, { v: "other", m() { return "o"; } }); P(get(leaf), call(leaf));
Object.setPrototypeOf(mid, null); P(get(leaf), T(() => call(leaf)));
Object.prototype.v = "OP"; P(get(leaf), get({}), get(base)); 
delete Object.prototype.v; P(get({}));
function hot(o, cut) { let s = ""; for (let i = 0; i < 12; i++) { s += get(o) + ","; if (i === cut) base2.v = "late"; if (i === cut + 3) delete base2.v; } return s; }
const base2 = {}, child = Object.create(Object.create(base2));
P(hot(child, 4)); P(hot(child, 4));
class A { m() { return 1; } } class B extends A {} class C extends B {}
const c = new C();
const go = () => { let n = 0; for (let i = 0; i < 4; i++) n += c.m(); return n; };
P(go()); B.prototype.m = () => 10; P(go()); C.prototype.m = () => 100; P(go()); c.m = () => 1000; P(go());
delete c.m; P(go()); delete C.prototype.m; P(go()); delete B.prototype.m; P(go());
A.prototype.m = 5; P(T(go));
const miss = Object.create(mid);
const look = (o) => o.absent;
for (let i = 0; i < 4; i++) P(look(miss));
mid.absent = "now"; P(look(miss)); mid.absent = undefined; P(look(miss));
const protos = []; for (let i = 0; i < 20; i++) protos.push({ id: i });
const mover = {}; const id = (o) => o.id;
for (let i = 0; i < 40; i++) { Object.setPrototypeOf(mover, protos[i % 20]); if (id(mover) !== i % 20) P("bad", i); }
const dictProto = {}; for (let i = 0; i < 100; i++) dictProto["k" + i] = i;
for (let i = 0; i < 90; i++) delete dictProto["k" + i];
const dc = Object.create(dictProto), k95 = (o) => o.k95;
P(k95(dc), k95(dc)); dictProto.k95 = "changed"; P(k95(dc)); delete dictProto.k95; P(k95(dc)); dictProto.k95 = "back"; P(k95(dc));
