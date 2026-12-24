const s = Object.prototype.toString;
class T { get [Symbol.toStringTag]() { return "T" } }
console.log(s.call(1), s.call(1.5)); delete Number.prototype[Symbol.toStringTag];
console.log(s.call(1), s.call("a"), s.call(""), s.call(true), s.call(Symbol()), s.call(1n), s.call(null), s.call(undefined), s.call([]), s.call({}), s.call(() => 1), s.call(new Date(0)), s.call(/a/), s.call(new T), s.call(new Map), s.call(new Proxy([], {})), s.call(new Error), s.call((function () { return arguments })()), s.call(Object(1)), s.call(Object("")), s.call(new Uint8Array(1)), s.call(Promise.resolve()), s.call(function* () {}()));
String.prototype[Symbol.toStringTag] = "Str"; console.log(s.call("x"), s.call(Object("x"))); delete String.prototype[Symbol.toStringTag]; console.log(s.call("x"));
const has = Object.prototype.hasOwnProperty;
const p = { up: 1, get acc() { return 1 } }, o = Object.create(p, { own: { value: 1 }, geta: { get() { return 2 } } });
for (let i = 0; i < 3; i++) console.log(["own", "geta", "up", "acc", "none", "toString", "__proto__", 0, "0"].map(k => has.call(o, k) + "").join());
const a = [1, , 3]; a.x = 1; console.log([0, 1, 2, 3, "0", "1", "length", "x", "map"].map(k => has.call(a, k)).join());
const f = function n(a, b) {}; console.log(["length", "name", "prototype", "call", 0].map(k => has.call(f, k)).join()); delete f.name; console.log(has.call(f, "name"), has.call(f, "length"));
console.log([0, 1, 5, "length", "at"].map(k => has.call("ab", k)).join(), has.call(5, "toFixed"), has.call(new Uint8Array(2), 1), has.call(new Uint8Array(2), 2), has.call(new Uint8Array(2), "1.5"));
const d = {}; for (let i = 0; i < 2000; i++) d["k" + i] = i; delete d.k5; console.log(has.call(d, "k5"), has.call(d, "k6"), has.call(d, "toString"));
(function (x) { console.log(has.call(arguments, 0), has.call(arguments, 1), has.call(arguments, "length"), has.call(arguments, "callee")); delete arguments[0]; console.log(has.call(arguments, 0)); })(1);
p.none = 1; console.log(has.call(o, "none")); o.none = 2; console.log(has.call(o, "none")); delete o.none; console.log(has.call(o, "none"), has.call(globalThis, "Array"), has.call(globalThis, "zzz"));
let lex = 1; var glob = 2; console.log(has.call(globalThis, "lex"), has.call(new Proxy({ a: 1 }, { getOwnPropertyDescriptor(t, k) { console.log("trap", k); return Reflect.getOwnPropertyDescriptor(t, k) } }), "a"));
try { has.call(null, { toString() { console.log("key first"); return "a" } }) } catch (e) { console.log(e.name) }
