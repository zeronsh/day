const log = (...a) => console.log(a.map(String).join(" "));
function f(a, b = a + 1, ...r) { return [a, b, r.length, arguments.length].join(); }
log(f(1), f(1, undefined), f(1, 2, 3, 4), f.length, f.name);
log(hoisted(), typeof later); function hoisted() { return "hoisted"; } var later = 1;
const counter = () => { let c = 0; return { inc: () => ++c, get: () => c }; };
const c1 = counter(), c2 = counter(); c1.inc(); c1.inc(); c2.inc(); log(c1.get(), c2.get());
function sloppy(a) { arguments[0] = 9; return a; } log(sloppy(1));
function strict(a) { "use strict"; arguments[0] = 9; return a + "," + (this === undefined); } log(strict(1));
log((function () { return typeof this; })(), (function () { return typeof this; }).call(5), (function () { "use strict"; return typeof this; }).call(5));
const o = { v: 1, m() { return this.v; }, arrow: () => typeof this, nested() { return (() => this.v)(); } }; log(o.m(), o.nested(), (0, o.m).call({ v: 2 }));
log((function fact(n) { return n < 2 ? 1 : n * fact(n - 1); })(10));
const add = (a) => (b) => (c) => a + b + c; log(add(1)(2)(3));
log(Math.max.apply(null, [1, 5, 3]), Math.max(...[1, 9], 4), f.bind(null, 7)(8), f.bind(null, 1, 2, 3).name, f.bind(null, 7).length);
function T(x) { if (!new.target) return new T(x); this.x = x; } T.prototype.get = function () { return this.x; }; log(T(3).get(), new T(4).get(), new T(1) instanceof T, T(1).constructor === T);
function R() { return { custom: 1 }; } log(new R().custom); function P() { this.a = 1; return 5; } log(new P().a);
let shadow = 1; { let shadow = 2; { let shadow = 3; log(shadow); } log(shadow); } log(shadow);
try { tdz; let tdz = 1; } catch (e) { log(e.name, e.message.includes("tdz")); }
try { const k = 1; k = 2; } catch (e) { log(e.name); }
try { undefined.foo; } catch (e) { log(e.name); } try { null.f(); } catch (e) { log(e.name); } try { (void 0)(); } catch (e) { log(e.name); } try { nope; } catch (e) { log(e.name, e.message); }
function many(a, b, c, d, e, g, h, i, j, k) { return [a, b, c, d, e, g, h, i, j, k].join(""); } log(many(1, 2, 3, 4, 5, 6, 7, 8, 9, 0), many(1, 2));
function defs(a, b = () => a, c = b()) { var a = 5; return [a, b(), c].join(); } log(defs(1));
function depth(n) { return n === 0 ? 0 : 1 + depth(n - 1); } log(depth(5000));
try { (function r() { r(); })(); } catch (e) { log(e instanceof RangeError); }
var fnExpr = function () {}; const arrowNamed = () => {}; log(fnExpr.name, arrowNamed.name, (class {}).name === "", ({ m() {} }).m.name, ({ get g() { return 1; } }).g);
log(eval("1+2"), eval("var ev = 5; ev * 2"), typeof ev, (0, eval)("typeof Math"), new Function("a", "b", "return a*b")(6, 7));
function ev2() { let local = 3; eval("local = 4; var made = 1"); return local + made; } log(ev2());
