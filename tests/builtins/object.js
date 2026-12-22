let failures = 0;
function same(actual, expected, label) {
	const a = JSON.stringify(actual), e = JSON.stringify(expected);
	if (a !== e) { failures++; console.log("FAIL", label, "\n  actual  ", a, "\n  expected", e); }
}
function throws(type, fn, label) {
	try { fn(); } catch (e) { if (e instanceof type) return; failures++; console.log("FAIL", label, "threw", String(e)); return; }
	failures++; console.log("FAIL", label, "did not throw");
}
{
	const sym = Symbol("s");
	const o = { b: 1, 2: "two", a: 2, 1: "one", [sym]: 3 };
	Object.defineProperty(o, "hidden", { value: 9 });
	same(Object.keys(o), ["1", "2", "b", "a"], "key order");
	same(Object.values(o), ["one", "two", 1, 2], "values");
	same(Object.entries(o), [["1", "one"], ["2", "two"], ["b", 1], ["a", 2]], "entries");
	same(Object.getOwnPropertyNames(o), ["1", "2", "b", "a", "hidden"], "names");
	same(Reflect.ownKeys(o).length, 6, "ownKeys");
	const copy = Object.assign({}, o, null, "xy", { get g() { return 7; } });
	same([copy, copy[sym]], [{ 0: "x", 1: "y", 2: "two", b: 1, a: 2, g: 7 }, 3], "assign");
	delete o.b; o.b = 5;
	same(Object.keys(o), ["1", "2", "a", "b"], "order after delete");
	const live = { get x() { delete this.y; return 1; }, y: 2, z: 3 };
	same(Object.values(live), [1, 3], "values skip keys deleted by a getter");
	const grow = { get x() { this.w = 4; return 1; }, y: 2 };
	same(Object.entries(grow), [["x", 1], ["y", 2]], "entries ignore keys added by a getter");
	const target = { set a(v) { source.b = 20; }, b: 0 };
	const source = { a: 1, b: 2 };
	same(Object.assign(target, source).b, 20, "assign reads live source");
	const wide = {};
	for (let i = 0; i < 300; i++) wide["k" + i] = i;
	for (let i = 0; i < 300; i += 2) delete wide["k" + i];
	same([Object.keys(wide).length, Object.values(Object.assign({}, wide)).length, Object.keys(wide)[3]], [150, 150, "k7"], "dictionary objects");
	same(Object.keys("abc"), ["0", "1", "2"], "string keys");
	same(Object.entries([5, , 6]), [["0", 5], ["2", 6]], "array entries");
	same(Object.keys(class { static a = 1; static m() {} }), ["a"], "class keys");
}
{
	const o = Object.freeze({ a: 1, n: { b: 2 } });
	throws(TypeError, () => { "use strict"; o.a = 2; }, "write frozen");
	same([Object.isFrozen(o), Object.isSealed(o), Object.isExtensible(o), Object.isFrozen(o.n)], [true, true, false, false], "frozen");
	same([Object.isFrozen(1), Object.isFrozen({}), Object.isFrozen(Object.preventExtensions({}))], [true, false, true], "isFrozen edge cases");
	throws(TypeError, () => Object.defineProperty({}, "a", { get() {}, value: 1 }), "mixed descriptor");
	throws(TypeError, () => Object.defineProperties({}, { a: 1 }), "bad descriptor");
	same(Object.getOwnPropertyDescriptor({ get a() { return 1; } }, "a").set, undefined, "accessor descriptor");
	same(Object.getOwnPropertyDescriptors({ a: 1 }), { a: { value: 1, writable: true, enumerable: true, configurable: true } }, "descriptors");
	same(Object.groupBy([1, 2, 3], x => x % 2 ? "odd" : "even"), { odd: [1, 3], even: [2] }, "groupBy");
	same(Object.fromEntries(new Map([["a", 1], [1, 2]])), { 1: 2, a: 1 }, "fromEntries");
	throws(TypeError, () => Object.fromEntries([1]), "fromEntries bad entry");
	throws(TypeError, () => Object.setPrototypeOf(Object.preventExtensions({}), {}), "setPrototypeOf");
	const cycle = {}; throws(TypeError, () => { cycle.__proto__ = Object.create(cycle); }, "cyclic prototype");
	same([[], () => 1, null, undefined, 1, "", true, new Date(0), /x/, new Error, (function () { return arguments; })(), JSON].map(x => Object.prototype.toString.call(x).slice(8, -1)),
		["Array", "Function", "Null", "Undefined", "Number", "String", "Boolean", "Date", "RegExp", "Error", "Arguments", "JSON"], "toString tags");
}
{
	function f(a, b) { return [this && this.x, a, b, arguments.length]; }
	same([f.call({ x: 1 }, 2, 3), f.apply({ x: 1 }, [4]), f.apply({ x: 2 }, { length: 2, 0: 5 })], [[1, 2, 3, 2], [1, 4, null, 1], [2, 5, null, 2]], "call and apply");
	const b = f.bind({ x: 7 }, 1);
	same([b(2, 3), b.name, b.length, b.bind(null, 9).name], [[7, 1, 2, 3], "bound f", 1, "bound bound f"], "bind");
	class P { constructor(...a) { this.a = a; } }
	const BP = P.bind(null, 1, 2);
	same([new BP(3).a, new BP() instanceof P, new BP() instanceof BP, "prototype" in BP], [[1, 2, 3], true, true, false], "bound constructor");
	same(new Function("a", "b", "return a * b")(6, 7), 42, "Function constructor");
	same(new Function("a", "b", "return a").toString(), "function anonymous(a,b\n) {\nreturn a\n}", "Function source");
	throws(SyntaxError, () => new Function("/*", "*/){"), "Function parameter injection");
	throws(SyntaxError, () => new Function("}) (function () {"), "Function body injection");
	same((function foo(a) { return a; }).toString(), "function foo(a) { return a; }", "toString");
	same([Array.prototype.map.toString(), f.name, f.length, (() => 1).name], ["function map() { [native code] }", "f", 2, ""], "native toString");
	same(Object.getOwnPropertyNames(function () {}).sort(), ["arguments", "caller", "length", "name", "prototype"].filter(k => Object.hasOwn(function () {}, k)), "function own names");
	delete f.name; same([f.name, Object.hasOwn(f, "name")], ["", false], "delete name");
}
{
	const e = new RangeError("m", { cause: 5 });
	same([String(e), e.cause, Object.keys(e), e instanceof Error, typeof e.stack, Object.hasOwn(e, "cause")], ["RangeError: m", 5, [], true, "string", true], "errors");
	same([Object.hasOwn(new Error, "message"), Object.hasOwn(new Error("", {}), "cause")], [false, false], "absent fields");
	const a = new AggregateError([1, 2], "all");
	same([a.errors, a.message, a.name], [[1, 2], "all", "AggregateError"], "aggregate");
	same([TypeError.prototype.name, Object.getPrototypeOf(TypeError) === Error, TypeError("x").message], ["TypeError", true, "x"], "types");
	class My extends TypeError { constructor() { super("my"); this.extra = 1; } }
	same([new My() instanceof TypeError, new My().message, Object.prototype.toString.call(new My())], [true, "my", "[object Error]"], "subclass");
	same(Error.prototype.toString.call({ name: "N", message: "" }), "N", "toString without message");
	function outer() { return new Error("trace"); }
	same(outer().stack.includes("outer"), true, "stack names functions");
}
{
	const log = [];
	const p = new Proxy({ a: 1, b: 2 }, new Proxy({}, { get(_, k) { log.push(k); } }));
	same([Object.keys(p), log.join()], [["a", "b"], "ownKeys,getOwnPropertyDescriptor,getOwnPropertyDescriptor"], "proxy keys traps");
	log.length = 0;
	same([Object.assign({}, p), log.join()], [{ a: 1, b: 2 }, "ownKeys,getOwnPropertyDescriptor,get,getOwnPropertyDescriptor,get"], "proxy assign traps");
	const { proxy, revoke } = Proxy.revocable([], {});
	same(Array.isArray(proxy), true, "isArray proxy");
	revoke(); revoke();
	throws(TypeError, () => Array.isArray(proxy), "isArray revoked");
	throws(TypeError, () => proxy.x, "revoked get");
	same(Reflect.construct(function () { return new.target === Date ? { ok: 1 } : 0; }, [], Date), { ok: 1 }, "Reflect.construct newTarget");
	same([Reflect.has({ a: 1 }, "a"), Reflect.set(Object.freeze({ a: 1 }), "a", 2), Reflect.get({ get a() { return this.b; } }, "a", { b: 3 })], [true, false, 3], "Reflect");
	throws(TypeError, () => Reflect.apply(1), "Reflect.apply");
}
{
	const registered = Symbol.for("registered");
	same(Object.getOwnPropertySymbols({ [registered]: 1 }).length, 1, "registered symbols are listed");
	for (const bad of [true, NaN, "1,2", Symbol(), 1n]) throws(TypeError, () => (function () {}).apply(null, bad), "apply with a primitive list");
	const handle = Proxy.revocable(function () {}, { get() { handle.revoke(); } });
	throws(TypeError, () => new handle.proxy(), "construct through a proxy revoked by its own trap");
	same(String(Object.getOwnPropertyDescriptor(Map.prototype, "size").get), "function get size() { [native code] }", "getter source");
}
if (failures) throw new Error(failures + " failures");
console.log("ok");
