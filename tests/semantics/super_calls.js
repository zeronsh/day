class A { constructor(a, b) { this.a = a; this.b = b; this.nt = new.target; } }
class B extends A { constructor(a, b, c) { super(a, b); this.c = c; } }
class C extends B {}
class D extends C { x = this.a + 1; y = new.target; }
class E extends A { constructor(early) { if (early) this.q = 1; super(1, 2); } }
class F extends A { constructor(r) { super(1, 2); if (r === 0) return { other: true }; if (r === 1) return 5; } }
class G extends Array { sum() { let s = 0; for (const x of this) s += x; return s; } }
class H extends G {}
class M extends Map {}
class N extends (class { constructor(...args) { this.args = args; } }) {}
class O extends (class { constructor(a, b, c) { this.list = [a, b, c, arguments.length]; } }) {}
class X extends Error { constructor(m) { super(m); this.name = "X"; } }
const run = (f) => { try { return f(); } catch (e) { return e.name + ": " + e.message; } };
const seen = [];
for (let i = 0; i < 6; i++) seen.push(run(() => new E(i > 2) && "ok").split(":")[0]);
console.log(seen.join());
let s = 0;
for (let i = 0; i < 100; i++) { const d = new D(i, 2, 3); s += d.a + d.b + d.c + d.x; if (d.nt !== D || d.y !== undefined) s = NaN; }
console.log(s);
for (let i = 0; i < 4; i++) console.log(JSON.stringify(run(() => new F(i))));
for (let i = 0; i < 4; i++) { const h = new H(1, 2, 3, i); console.log(h.sum(), h.length, h instanceof G, new M([[1, i]]).get(1)); }
for (let i = 0; i < 3; i++) console.log(new N(1, 2, 3).args.length, new N().args.length, new N(...new Array(300)).args.length, new O(1).list.join(), new O(1, 2, 3, 4).list.join());
for (let i = 0; i < 3; i++) { const e = new X("boom"); console.log(e.name, e.message, e instanceof X, e.stack.includes("boom")); }
function Base(a) { this.v = a; this.isNew = new.target !== undefined; }
class P extends Base {}
for (let i = 0; i < 3; i++) console.log(new P(i).v, new P(i).isNew, Object.getPrototypeOf(new P(i)) === P.prototype);
for (let i = 0; i < 3; i++) { const r = Reflect.construct(P, [i], Object); console.log(r.v, Object.getPrototypeOf(r) === Object.prototype, r instanceof P); }
for (let i = 0; i < 3; i++) { const r = Reflect.construct(B, [i, 1, 2], A); console.log(r.a, r.c, r.constructor === A); }
Object.setPrototypeOf(P, class { constructor() { this.swapped = true; } });
console.log(new P(1).swapped, new P(1).v);
Object.setPrototypeOf(P, null);
console.log(run(() => new P(1)).split(":")[0]);
class Q extends A {}
for (let i = 0; i < 5; i++) { if (i === 3) Q.prototype.extra = "e"; const q = new Q(i, 0); console.log(q.a, q.extra); }
console.log(run(() => Q(1)).split(":")[0], run(() => { class R extends A { constructor() {} } return new R(); }).split(":")[0]);
let depth = 0;
class Deep extends A { constructor() { depth++; new Deep(); super(); } }
console.log(run(() => new Deep()).split(":")[0], depth > 1000);
