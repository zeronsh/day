const show = (...xs) => print(xs.map(x => typeof x === "string" ? x : String(x)).join(" "));
const attempt = f => { try { return f(); } catch (e) { return e.name + ": " + e.message; } };

function plain(a, b) { return arguments.length; }
show(plain(), plain(1), plain(1, 2), plain(1, 2, 3), plain(...[1, 2, 3, 4]), plain.call(null, 1), plain.apply(null, [1, 2, 3]), Reflect.apply(plain, null, [1]));

function reassigned(a, b) { if (arguments.length < 2) { b = a; a = "d"; } return a + ":" + b + ":" + arguments.length; }
show(reassigned(1), reassigned(1, 2), reassigned());

function strict(a) { "use strict"; a = 9; return arguments.length + a; }
show(strict(), strict(1, 2));

function curried(a, b) {
  switch (arguments.length) {
    case 0: return curried;
    case 1: return c => curried(a, c);
    default: return a - b;
  }
}
show(curried()(7)(3), curried(9, 1));

function called() { return attempt(() => 0) + arguments.length(); }
show(attempt(called).split(":")[0]);
function optional() { return arguments?.length; }
show(optional(1, 2));
function tagged() { return arguments.length`x`; }
show(attempt(tagged).split(":")[0]);

function written() { arguments.length = 7; return arguments.length; }
function bumped() { arguments.length++; return arguments.length; }
function removed() { const gone = delete arguments.length; return gone + ":" + arguments.length; }
function destructured() { [arguments.length] = [5]; return arguments.length; }
function looped() { for (arguments.length of [3, 4]); return arguments.length; }
show(written(1), bumped(1), removed(1), destructured(1), looped(1));

function escaping(x) { const n = arguments.length; const o = arguments; o.length = 8; return n + ":" + arguments.length; }
show(escaping(1, 2));
function captured() { return (() => arguments.length)(); }
show(captured(1, 2, 3));
function mixed(a) { let s = 0; for (let i = 0; i < arguments.length; i++) s += arguments[i]; return s; }
show(mixed(1, 2, 3));
function evaluated() { return eval("arguments.length = 4; arguments.length"); }
show(evaluated(1));
function shadowed(arguments) { return arguments.length; }
show(shadowed("four"));
function redeclared() { var arguments; return arguments.length; }
function reinitialised() { var arguments = "abc"; return arguments.length; }
show(redeclared(1, 2), reinitialised(1));
function scoped() { with ({ arguments: "xy" }) { return arguments.length; } }
show(scoped(1, 2, 3));
function rested(...all) { return arguments.length + ":" + all.join(); }
show(rested(1, 2), rested());
function defaulted(a = arguments.length, b = a) { return a + ":" + b + ":" + arguments.length; }
show(defaulted(), defaulted(undefined, 5), defaulted(1, 2, 3));

show(rested.length, (function () { return delete (arguments.length) + ":" + arguments.length; })(1), (function () { return delete arguments?.length + ":" + arguments.length; })(1));
function byArray(x) { [arguments[0]] = [5]; return x; }
function byObject(x) { ({ y: arguments[0] } = { y: 6 }); return x; }
function byDefault(x) { [arguments[0] = 3] = []; return x; }
function byRest(x) { [...arguments[0]] = [[6]]; return x; }
function byOf(x) { for (arguments[0] of [3, 4]); return x; }
function byIn(x) { for (arguments[0] in { q: 1 }); return x; }
show(byArray(1), byObject(1), byDefault(1), byOf(1), byIn(1), byRest([1]));

function* generated() { yield arguments.length; const x = yield arguments.length + 1; yield x + arguments.length; }
{ const g = generated(1, 2); show(g.next().value, g.next().value, g.next(10).value); }
async function awaited() { await null; return arguments.length; }
awaited(1, 2, 3).then(n => show("async", n));

class K {
  constructor() { this.n = arguments.length; }
  method() { return arguments.length; }
  get got() { return arguments.length; }
  set put(v) { this.n = arguments.length; }
}
class L extends K { constructor() { super(1, 2, 3, 4); this.m = arguments.length; } }
{ const k = new K(1, 2), l = new L(1); k.put = 5; show(new K(1, 2).n, k.n, k.method(1, 2, 3), k.got, l.n, l.m); }
show([1, 2].map(function () { return arguments.length; }), [3, 1].reduce(function () { return arguments.length; }), "ab".replace(/b/, function () { return arguments.length; }));
show(plain.bind(null, 1, 2)(3));
Object.prototype.length = 99;
show(plain(1));
delete Object.prototype.length;

function called(f) { try { return f(1, 2); } catch (e) { return e.name + ": " + e.message; } }
show(called(function () { return arguments.length(); }));
show(called(function () { return arguments.length?.(); }));
show(called(function () { return (arguments.length)?.(arguments.length); }));
show(called(function () { return arguments?.length?.(...[1]); }));
show(called(function () { return arguments.length?.toString?.() + arguments.length.toFixed(1); }));
Object.defineProperty(Number.prototype, "length", { value: () => "wrong", configurable: true });
show(called(function () { return arguments.length(); }));
delete Number.prototype.length;
