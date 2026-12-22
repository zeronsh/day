var out = [];
function show() { out.push([this && this.n, arguments.length, Array.prototype.join.call(arguments, ",")].join("|")); return arguments.length; }
function w0() { return show.apply(this, arguments); }
function w2(a, b) { "use strict"; return show.apply(this, arguments); }
function w2s(a, b) { return show.apply(this, arguments); }
function wl(a, b) { "use strict"; if (arguments.length > 1) return show.apply(this, arguments) + a; return show.apply({ n: a }, arguments); }
var o = { n: 7, w0, w2, w2s, wl };
for (var i = 0; i < 3; i++) { o.w0(); o.w0(1); o.w0(1, 2, 3); o.w2(); o.w2(1); o.w2(1, 2); o.w2(1, 2, 3, 4); o.w2s(5); o.w2s(5, 6, 7); o.wl(1); o.wl(1, 2, 3); }
var other = { apply: function (t, a) { a[0] = 9; out.push("other " + a.length + " " + Object.prototype.toString.call(a) + (a === this.last)); this.last = a; return a; } };
function twice(x) { "use strict"; var p = other.apply(this, arguments); var q = other.apply(this, arguments); return [p === q, x, show.apply(this, arguments)].join(); }
out.push(twice(1, 2, 3)); out.push(twice(1)); out.push(twice());
function sloppy(x) { other.apply(this, arguments); return x; }
out.push(sloppy(1));
function max() { return Math.max.apply(Math, arguments); }
out.push(max(3, 9, 2), max(), [1, 5].map(max).join());
var bound = show.bind({ n: "b" }, "first");
function toBound() { return bound.apply(null, arguments); }
toBound(1, 2);
var prox = new Proxy(show, { apply(t, th, a) { out.push("trap " + a.join()); return Reflect.apply(t, th, a); } });
function toProxy() { return prox.apply({ n: "p" }, arguments); }
toProxy(4, 5);
class K { constructor() {} }
function bad() { return K.apply(this, arguments); }
try { bad(1, 2); } catch (e) { out.push(e.name + ": " + e.message); }
function badTarget() { return (void 0).apply(this, arguments); }
try { badTarget(1); } catch (e) { out.push(e.name + ": " + e.message); }
function thrower() { throw new Error("x" + arguments.length); }
function caught() { try { return thrower.apply(this, arguments); } catch (e) { return e.message + show.apply(this, arguments); } }
out.push(caught(1, 2, 3, 4));
function rec(n) { "use strict"; if (n === 0) return arguments.length; return next.apply(null, arguments); }
function next(n, a) { return rec(n - 1, a, n, n, n); }
out.push(rec(500, 1));
var Cls = function () { return function () { this.initialize.apply(this, arguments); }; };
var A = Cls(), B = Cls(), C = Cls();
A.prototype = { initialize: function (x, y) { this.x = x; this.y = y; } };
B.prototype = { initialize: function (x) { this.x = x; this.z = arguments.length; } };
C.prototype = { initialize: function () { this.sum = 0; for (var i = 0; i < arguments.length; i++) this.sum += arguments[i]; } };
for (var i = 0; i < 50; i++) { var a = new A(i, 2), b = new B(i, 1, 2, 3), c = new C(1, 2, 3, i); if (i % 7 === 0) out.push(JSON.stringify([a, b, c, a instanceof A, b instanceof A, c instanceof C])); }
A.prototype = { initialize: function () { this.other = 1; } };
out.push(JSON.stringify(new A(1)), new A() instanceof A);
function manyMissing(a, b, c, d) { this.v = [a, b, c, d]; }
manyMissing.prototype = { k: 1 };
for (var i = 0; i < 5; i++) out.push(JSON.stringify(new manyMissing(i)));
function gc() { var keep = []; for (var i = 0; i < 20000; i++) keep.push({ i }); return keep.length; }
function pressure() { gc(); return show.apply(this, arguments); }
out.push(pressure({ toString() { return "obj"; } }, "s" + 1, [1, 2]));
function nested() { var self = this; return (function () { return show.apply(self, arguments); }).apply(this, arguments); }
nested.call({ n: "nest" }, 1, 2, 3);
function deep() { return deep.apply(this, arguments); }
try { deep(1, 2, 3); } catch (e) { out.push(e instanceof RangeError); }
function wide() { return show.apply({ n: 0 }, arguments); }
out.push(wide.apply(null, Array.from({ length: 3000 }, (_, i) => i)));
function self() { return Function.prototype.apply.apply(show, arguments); }
out.push(self({ n: "s" }, [1, 2]));
function saved() { "use strict"; show.apply(this, arguments); arguments.length; return (() => show.apply(this, [1]))(); }
saved(1);
function lenOnly() { var n = arguments.length; show.apply(this, arguments); return n; }
out.push(lenOnly(1, 2, 3, 4, 5));
console.log(out.map(s => String(s).slice(0, 200)).join("\n"));
