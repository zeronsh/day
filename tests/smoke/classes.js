const log = (...a) => console.log(a.map(String).join(" "));
class A { #p = 1; static s = "S"; static #count = 0; f = this.#p + 1; ["c" + 1] = 3; constructor(v) { this.v = v; A.#count++; }
  get p() { return this.#p; } set p(x) { this.#p = x * 2; } #priv() { return "priv" + this.#p; } call() { return this.#priv(); }
  static count() { return A.#count; } static { this.block = "static-block"; } static has(o) { return #p in o; } *gen() { yield 1; yield 2; } toString() { return `A(${this.v})`; } }
class B extends A { constructor(v) { super(v); this.b = "b"; } toString() { return "B:" + super.toString(); } get p() { return super.p + 100; } set p(x) { super.p = x; } static make() { return new this(9); } static count() { return "sub" + super.count(); } }
const a = new A(5), b = new B(6);
log(a, b, a.f, a.c1, a.p, b.p, a.call(), A.s, B.s, A.count(), B.count(), A.block, [...b.gen()]); a.p = 4; b.p = 5; log(a.p, b.p);
log(b instanceof A, B.make(), A.has(b), A.has({}), Object.getPrototypeOf(B) === A, typeof A, A.name, A.length, B.prototype.constructor === B);
try { A(); } catch (e) { log(e.name); } try { new (class extends A { constructor() { this.x = 1; } })(); } catch (e) { log(e.name); }
try { A.prototype.call.call({}); } catch (e) { log(e.name); }
class Stack extends Array { top() { return this[this.length - 1]; } } const s = new Stack(); s.push(1, 2, 3); log(s.top(), s.length, s instanceof Array, s.map((x) => x * 2) instanceof Stack, s.map((x) => x * 2).top());
class E2 extends Error { constructor(m) { super(m); this.name = "E2"; } } try { throw new E2("boom"); } catch (e) { log(e, e instanceof E2, e instanceof Error, e.message); }
class Base { constructor() { this.kind = new.target.name; } } class Derived extends Base {} log(new Base().kind, new Derived().kind);
const M = (S) => class extends S { mixed() { return "mixed" + this.v; } }; log(new (M(A))(1).mixed());
class G { static async a() { return 1; } static get [Symbol.species]() { return 1; } 'quoted name'() { return "q"; } 123() { return "n"; } } const g = new G(); log(g["quoted name"](), g[123]());
log(Object.getOwnPropertyNames(A.prototype).join(), Object.keys(a).join()); class Null extends null { static x = 1; } log(Null.x);
const o = { __proto__: { hi() { return "proto"; } }, hi() { return super.hi() + "!"; } }; log(o.hi());
class Order { [(log("k1"), "a")] = log("v1"); static [(log("k2"), "b")] = log("v2"); } new Order();
