const show = (label, v) => console.log(label, JSON.stringify(v));
const attempt = (label, f) => { try { show(label, f()); } catch (e) { show(label, "threw " + (e instanceof Error ? e.name : String(e))); } };
const attrs = (o, k) => { const d = Object.getOwnPropertyDescriptor(o, k); return d && ["writable", "enumerable", "configurable"].filter(a => d[a]).concat(typeof d.get, typeof d.set).join(); };
class A {
	x = 1; ["comp" + "uted"] = this.x + 1; #p = 5; static s = "static"; static #sp = 9;
	constructor(v) { this.v = v; }
	get p() { return this.#p; } set p(v) { this.#p = v; }
	#m() { return this.#p * 2; } callM() { return this.#m(); }
	get #acc() { return "acc" + this.#p; } set #acc(v) { this.#p = v; }
	acc(v) { if (v !== undefined) this.#acc = v; return this.#acc; }
	static sp() { return A.#sp++; } static has(o) { return #p in o; }
	static #sm() { return "sm"; } static callSm() { return this.#sm(); }
	bump() { return [this.#p++, ++this.#p, this.#p **= 2, this.#p ??= 3]; }
	writeMethod() { this.#m = 1; }
	[Symbol.toPrimitive]() { return 42; }
	static { this.block = this.s + "!"; }
	*gen() { yield this.#p; } async am() { }
}
const a = new A("v");
show("fields", a);
show("private", [a.p, (a.p = 6, a.p), a.callM(), a.acc(), a.acc(8), A.sp(), A.sp(), A.has(a), A.has({}), A.callSm(), A.block]);
show("bump", a.bump());
show("coerce", a + 1);
show("generator method", [...a.gen()]);
attempt("write private method", () => a.writeMethod());
attempt("wrong receiver", () => A.prototype.callM.call({}));
attempt("wrong receiver get", () => Object.getOwnPropertyDescriptor(A.prototype, "p").get.call({}));
attempt("wrong receiver static", () => A.callSm.call(class extends A { }));
attempt("in primitive", () => A.has(1));
attempt("call class", () => A());
attempt("new method", () => new a.callM());
show("shape", [typeof A, A.name, A.length, Object.getOwnPropertyNames(A), Object.getOwnPropertyNames(A.prototype), Object.keys(A)]);
show("attributes", [attrs(A, "prototype"), attrs(A.prototype, "constructor"), attrs(A.prototype, "callM"), attrs(A.prototype, "p"), attrs(a, "x"), attrs(A, "s")]);
class B extends A {
	y = super.callM.name; z;
	constructor(...args) { const f = () => super(...args); f(); this.after = this.x; }
	get p() { return "B" + super.p; } set p(v) { super.p = v; }
	callM() { return "B" + super.callM(); }
	static sp() { return "B" + super.sp(); }
	setSuper() { super.fresh = 1; return Object.keys(this).includes("fresh"); }
	arrow() { return (() => (() => super.callM())())(); }
	dyn(k) { return super[k](); }
}
const b = new B("bv");
show("derived", b);
show("super", [b.p, (b.p = 3, b.p), b.callM(), B.sp(), b.setSuper(), b.arrow(), b.dyn("callM"), b instanceof A, B.s, Object.getPrototypeOf(B) === A]);
attempt("no super", () => new (class extends A { constructor() { } }));
attempt("super twice", () => new (class extends A { constructor() { super(); super(); } }));
attempt("return object", () => new (class extends A { constructor() { return { r: 1 }; } }));
attempt("return primitive", () => new (class extends A { constructor() { super(); return 1; } }));
attempt("this before super", () => new (class extends A { constructor() { this.q = 1; super(); } }));
attempt("extends null", () => { class N extends null { static f() { return 1; } } return [N.f(), Object.getPrototypeOf(N.prototype)]; });
attempt("new extends null", () => new (class extends null { }));
for (const bad of [undefined, 1, {}, () => 1, function* () { }]) attempt("extends bad", () => { class X extends bad { } });
attempt("extends bad prototype", () => { function F() { } F.prototype = 3; class X extends F { } });
attempt("tdz", () => { class C extends C { } });
attempt("inner name", () => { class C { static f() { C = 1; } } C.f(); });
attempt("static prototype", () => { const k = "prototype"; class C { static [k]() { } } });
const anon = class { };
const holder = { c: class { }, f: function () { }, g: () => 1, ["k" + 1]: () => 1, [Symbol("desc")]: class { static x = 1; }, get acc() { return 1; } };
show("names", [anon.name, holder.c.name, holder.f.name, holder.g.name, holder.k1.name, holder[Object.getOwnPropertySymbols(holder)[0]].name, Object.getOwnPropertyDescriptor(holder, "acc").get.name]);
class Named { static name = "own"; static ["m" + 1]() { } get [Symbol.iterator]() { } }
show("own name", [Named.name, Named.m1.name, Object.getOwnPropertyDescriptor(Named.prototype, Symbol.iterator).get.name]);
class Arr extends Array { sum() { return this.reduce((x, y) => x + y, 0); } }
const arr = Arr.from([1, 2, 3]);
show("extends Array", [arr.sum(), arr.length, arr.map(x => x * 2).sum(), arr instanceof Arr, Array.isArray(arr)]);
class Err extends Error { constructor(m) { super(m); this.name = "Err"; } }
show("extends Error", [String(new Err("boom")), new Err("x") instanceof Err]);
class Stamp { constructor(o) { return o; } }
class Stamper extends Stamp { #v = 1; static has(o) { return #v in o; } static get(o) { return o.#v; } }
const foreign = {};
new Stamper(foreign);
show("stamped", [Stamper.has(foreign), Stamper.get(foreign), Object.getOwnPropertyNames(foreign).length, Reflect.ownKeys(foreign).length]);
attempt("stamped twice", () => new Stamper(foreign));
const order = [];
const note = v => (order.push(v), v);
class Order { static [note("a")] = note("va"); [note("b")] = note("vb"); static { note("block"); } [note("c")]() { } static [note("d")] = note("vd"); }
new Order;
show("evaluation order", order);
const obj = { __proto__: { hi() { return "proto hi"; } }, hi() { return super.hi() + "!"; }, "__proto__x": 1 };
show("object super", [obj.hi(), Object.keys(obj)]);
show("new.target", [(function () { return new.target; })() === undefined, (new (function F() { this.t = new.target === F; })).t]);
attempt("symbol accessor pair", () => { class C { get v() { return this._v; } set v(x) { this._v = x * 2; } } const c = new C; c.v = 4; return [c.v, c.v += 1]; });
