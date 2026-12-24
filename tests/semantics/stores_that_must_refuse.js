const out = []; const T = (n, f) => { let r; try { r = f(); } catch (e) { r = e.name; } out.push(n + ": " + (typeof r === "string" ? r : JSON.stringify(r))); };
"use strict";
function filled(k) { const o = {}; for (let i = 0; i < k; i++) o["p" + i] = i; return o; }
for (let k = 0; k < 12; k++) {
  const add = (o) => { "use strict"; o.zz = 7; return o; };
  const adds = (o) => { o.zz = 7; return o; };
  for (let r = 0; r < 200; r++) { add(filled(k)); adds(filled(k)); }
  T("prevent " + k, () => add(Object.preventExtensions(filled(k))));
  T("sloppy " + k, () => adds(Object.preventExtensions(filled(k))));
  T("seal " + k, () => add(Object.seal(filled(k))));
  T("freeze " + k, () => adds(Object.freeze(filled(k))));
  const key = "zz"; const addk = (o, key) => { "use strict"; o[key] = 7; return o; };
  for (let r = 0; r < 200; r++) addk(filled(k), key);
  T("keyed " + k, () => addk(Object.preventExtensions(filled(k)), key));
  T("refl " + k, () => Reflect.set(Object.preventExtensions(filled(k)), "zz", 1));
  const child = Object.create(filled(k)); T("child " + k, () => add(child)); T("child' " + k, () => Object.keys(child));
}
const app = (a, n, v) => { "use strict"; a[n] = v; return a.length + ":" + a.join(); };
for (let r = 0; r < 200; r++) app([1, 2, 3], 3, 4);
const fixed = () => { const a = [1, 2, 3]; a.push(4); a.pop(); Object.defineProperty(a, "length", { writable: false }); return a; };
T("fixed", () => app(fixed(), 3, 9)); T("fixed in", () => app(fixed(), 1, 9)); T("fixed push", () => fixed().push(1)); T("fixed set", () => Reflect.set(fixed(), 3, 1));
T("fixed length", () => { "use strict"; const a = fixed(); a.length = 1; return a; });
T("fixed splice", () => fixed().splice(1, 1)); T("fixed copy", () => { const a = fixed(); a.copyWithin(1, 0); return a; }); T("fixed unshift", () => fixed().unshift(1));
T("proxy in", () => [5 in new Proxy([1, 2], {}), 1 in new Proxy([1, 2], {}), "1" in new Proxy([1, 2], { has: (t, k) => typeof k === "string" && k === "7" })]);
T("class length", () => { class A extends Array { length = 3; } return new A().length; });
T("class length 2", () => { class A extends Array { constructor() { super(1, 2, 3); } } class B extends A { length = 1 } return new B(); });
T("class name", () => { class F extends Function { name = "q"; length = 9; } const f = new F(); return [f.name, f.length, Object.getOwnPropertyDescriptor(f, "name")]; });
T("in getter", () => { const o = { get x() { return 1; } }; const c = Object.create(o); const g = (o, k) => k in o; let s = 0; for (let i = 0; i < 100; i++) s += g(c, "x") + g(c, "y"); o.y = 1; return [s, g(c, "y"), delete o.x, g(c, "x")]; });
Object.prototype[1000] = "far";
T("indexed", () => { const a = [1, 2]; app(a, 2, 5); return [a[1000], a[999], 1000 in a, a[2]]; });
T("i fixed", () => app(fixed(), 3, 9)); T("i set", () => Reflect.set(fixed(), 3, 1)); T("i frozen", () => app(Object.freeze([1, 2]), 1, 3)); T("i prevent", () => app(Object.preventExtensions([1, 2]), 2, 3));
T("i arr", () => { const a = [1, , 3]; a[1] = 2; a[3] = 4; return a; }); T("i sealed", () => app(Object.seal([1, 2]), 1, 3));
T("i args", () => (function (a, b) { arguments[0] = 9; arguments[2] = 7; return [a, b, arguments.length, arguments[2], [...arguments]]; })(1, 2));
Object.defineProperty(Object.prototype, 3, { set(v) { out.push("setter " + v); }, get() { return "got"; }, configurable: true });
T("i setter", () => app([1, 2, 3], 3, 9)); T("i setter hole", () => { const a = [1, 2, 3, , 5]; a[3] = 1; return a[3]; }); T("i push", () => [1, 2, 3].push(5)); T("i lit", () => [1, 2, 3, 4]); T("i map", () => [1, 2, 3, 4].map((x) => x * 2)); T("i object", () => { const o = { 0: 1, 1: 2, 2: 3 }; o[3] = 1; return Object.keys(o); });
delete Object.prototype[3]; delete Object.prototype[1000];
T("clean", () => app([1, 2, 3], 3, 9));
T("inst", () => { class A { } class B extends A { } class C extends B { } class D extends C { } class E extends D { } const x = new E(); const q = (o, c) => o instanceof c; let s = 0; for (let i = 0; i < 50; i++) s += q(x, A) + q(x, B) * 2 + q(x, Array) * 4; Object.setPrototypeOf(B.prototype, Array.prototype); return [s, q(x, A), q(x, Array), q(x, B)]; });
T("inst2", () => { function A() { } const q = (o, c) => o instanceof c; let o = {}; for (let i = 0; i < 6; i++) o = Object.create(o); const r = []; for (let i = 0; i < 20; i++) r.push(q(o, A)); A.prototype = Object.getPrototypeOf(Object.getPrototypeOf(Object.getPrototypeOf(o))); r.push(q(o, A)); A.prototype = {}; r.push(q(o, A)); return r.map(Number).join(""); });
T("forin", () => { const o = { a: 1, b: 2 }; const f = (o) => { const r = []; for (const k in o) r.push(k); return r.join(); }; const r = []; for (let i = 0; i < 5; i++) r.push(f(o)); Object.prototype.zq = 1; r.push(f(o)); delete Object.prototype.zq; r.push(f(o)); o.c = 1; r.push(f(o)); delete o.a; r.push(f(o)); Object.defineProperty(o, "b", { enumerable: false }); r.push(f(o)); return r; });
T("maparg", () => { const f = function (a, b, c) { "x"; a = 10; arguments[1] = 20; delete arguments[2]; c = 30; return [a, b, c, [...arguments], arguments.length, Object.keys(arguments)]; }; return [f(1), f(1, 2), f(1, 2, 3), f(1, 2, 3, 4, 5), f()]; });
console.log(out.join("\n"));
