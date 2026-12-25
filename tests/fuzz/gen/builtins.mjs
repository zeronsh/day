const OWNERS = ["Object", "Function", "Array", "String", "Number", "Boolean", "Symbol", "BigInt", "Math", "JSON", "Reflect", "Proxy", "Map", "Set", "WeakMap", "WeakSet", "Date", "RegExp", "Error", "AggregateError", "ArrayBuffer", "DataView", "Uint8Array", "Float64Array", "BigInt64Array", "Uint8ClampedArray", "Iterator", "Promise", "Atomics", "SharedArrayBuffer"];
const SKIP = /random|getPrototypeOf|now|[lL]ocale|captureStackTrace|stackTrace|wait|notify|pause|caller|arguments|parse$|prepareStack|__|input|lastMatch|lastParen|leftContext|rightContext|\$|metadata|Temporal/;
const HELPERS = ["map", "filter", "take", "drop", "flatMap", "reduce", "toArray", "forEach", "some", "every", "find", "next", "return", "throw"];

function names(owner, proto) {
  const o = proto ? globalThis[owner].prototype : globalThis[owner];
  const own = o === undefined ? [] : Reflect.ownKeys(o);
  const inherited = proto && /Array$/.test(owner) && owner !== "Array" ? Reflect.ownKeys(Object.getPrototypeOf(o)) : [];
  return [...own, ...inherited].filter((k) => k !== "constructor" && k !== "prototype" && !SKIP.test(String(k)) && !(owner === "Date" && !proto) && !(owner === "Atomics" && !/^(add|and|compareExchange|exchange|load|or|store|sub|xor|isLockFree)$/.test(String(k))));
}

const METHODS = OWNERS.filter((o) => globalThis[o]).map((o) => ({ owner: o, statics: names(o, false), protos: typeof globalThis[o] === "function" && globalThis[o].prototype ? names(o, true) : [] }));

const RECEIVERS = {
  Array: ["[]", "[3, 1, 2]", "[1, , 3]", "[[1, [2, [3]]], 4]", "Object.freeze([1, 2])", "{ length: 3, 0: 'a', 2: 'c' }", "P2([1, 2, 3])", "Object.assign([5, 6], { x: 1 })", "['b', undefined, 'a', , 1]", "new (class X extends Array {})(1, 2, 3)", "sparse()"],
  String: ["''", "'abc'", "'aXbXc'", "'\\u{1f600}x\\ud800'", "new String('hey')", "'  pad '", "'\\u00df\\u0130'"], Number: ["0", "-0", "1.5", "NaN", "255", "123456789012", "-1e-7", "new Number(3)", "123.456"],
  Boolean: ["true", "new Boolean(false)"], Symbol: ["Symbol('d')", "Symbol.iterator", "Object(Symbol('w'))"], BigInt: ["10n", "-5n", "Object(3n)", "2n ** 70n"],
  Function: ["function f(a, b) { 'use strict'; return [typeof this, a, b, arguments.length]; }", "(...a) => a.length", "class Q {}", "f2.bind(1, 2)", "Math.max", "async function g() {}"],
  Map: ["new Map([[1, 'a'], ['k', 2], [NaN, 3]])", "new Map()"], Set: ["new Set([1, 'a', NaN])", "new Set()", "new Set([3, 2, 1])"], WeakMap: ["new WeakMap([[key, 1]])"], WeakSet: ["new WeakSet([key])"],
  Date: ["new Date(0)", "new Date(NaN)", "new Date(1e12)", "new Date(-1)"], RegExp: ["/a(b)?/g", "/(?<n>x)|b/y", "/./dgu", "Object.assign(/b/g, { lastIndex: 1 })", "/[a-c]+/iv"],
  Error: ["new Error('m')", "new TypeError('t', { cause: 1 })", "{ name: 'N', message: 'M' }"], ArrayBuffer: ["new ArrayBuffer(8)", "new ArrayBuffer(4, { maxByteLength: 16 })", "gone()"], SharedArrayBuffer: ["new SharedArrayBuffer(8)", "new SharedArrayBuffer(4, { maxByteLength: 8 })"],
  DataView: ["new DataView(new ArrayBuffer(16))", "new DataView(new ArrayBuffer(16), 4, 8)", "new DataView(new ArrayBuffer(4, { maxByteLength: 8 }), 2)"],
  Typed: ["new T([3, 1, 2])", "new T(0)", "new T(new ArrayBuffer(16), 8)", "new T(new ArrayBuffer(8, { maxByteLength: 32 }))", "new T(gone())", "Object.assign(new T(4), { x: 1 })"],
  Iterator: ["[1, 2, 3].values()", "gen()", "IT(3)", "new Map([[1, 2]]).entries()", "Iterator.from(IT(2))", "gen().map((x) => x)", "{ next() { L('next'); return { done: false, value: 1 }; }, return() { L('ret'); return {}; } }"],
  Promise: ["Promise.resolve(1)", "{ then(a) { L('then'); a(3); } }"], Object: ["{}", "{ a: 1, b: 2 }", "Object.freeze({ a: 1 })", "Object.create(null)", "P2({ a: 1 })", "Object.create({ inherited: 1 }, { hidden: { value: 2 } })"],
};
const COMMON = ["undefined", "null", "true", "0", "-0", "1", "2", "3", "-1", "1.5", "NaN", "Infinity", "-Infinity", "1000", "2 ** 53 - 1", "''", "'a'", "'1'", "'length'", "'abc'", "Symbol.iterator", "10n", "-1n", "V(1)", "V(-2)", "V('b')", "V(undefined)", "V(Symbol('no'))", "V(2n)", "BAD", "{}", "key"];
const CALLBACKS = ["(x) => x", "(a, b) => b - a", "(a, b) => a + b", "(...a) => { L(S(a[0]), a.length); return a[0]; }", "() => { throw new RangeError('cb'); }", "function () { \"use strict\"; L(typeof this); return this; }", "(x) => [x, [x]]", "(x) => x > 1", "() => true", "class {}", "f2", "Math.max", "P2(() => 1)"];
const LISTS = ["[]", "[1, 2]", "[[1, 2], [3, 4]]", "['a', 'b']", "IT(2)", "gen()", "new Set([1, 5])", "'xy'", "{ length: 2, 0: 1 }", "P2([4, 5])", "new Map([[1, 2]])", "new Uint8Array([7, 8])", "{ size: 2, has(x) { L('has'); return x === 1; }, keys() { L('keys'); return [1, 9].values(); } }"];
const BAGS = ["{ value: 1 }", "{ get() { return 5; } }", "{ value: 1, writable: true, enumerable: true, configurable: true }", "P2({ value: 1, get a() { return 1; } })", "{ a: { value: 1 }, b: { get() { return 2; } } }", "{ cause: 0 }", "{ maxByteLength: V(16) }", "{ mode: 'longest', padding: [] }", "{ [Symbol.species]: Array }", "{ start: 0, end: 1 }", "/b/g", "new ArrayBuffer(8)", "new Uint8Array(4)", "new Float64Array([1.5, NaN])", "new BigInt64Array(2)"];

const ROUNDED = /^(a?(cos|sin|tan)h?|atan2|cbrt|expm1|exp|log\w*|hypot|pow)$/;

export function builtins(r) {
  const any = (depth = 1) => r.weighted([[5, () => r.pick(COMMON)], [2, () => r.pick(CALLBACKS)], [2, () => r.pick(LISTS)], [1.5, () => r.pick(BAGS)], [1, () => r.pick(RECEIVERS[r.pick(Object.keys(RECEIVERS))])]])().replace(/\bT\b/g, "Int16Array");
  const wrap = (x) => (/^(function|class|async|\{)/.test(x) ? `(${x})` : x);
  const args = () => r.list(r.weighted([[1, 0], [4, 1], [4, 2], [2, 3], [0.5, 4]]), () => any()).join(", ");
  const key = (k) => (typeof k === "symbol" ? `[${k.description}]` : `[${JSON.stringify(k)}]`);
  const out = [
    `var LOG = [], key = { key: 1 };`,
    `function L(...v) { if (LOG.length < 60) LOG.push(v.join("/")); }`,
    `function V(x) { return { valueOf() { L("valueOf"); return x; }, toString() { L("toString"); return String(x); } }; }`,
    `var BAD = { valueOf() { L("bad"); throw new EvalError("bad"); }, toString() { L("badString"); throw new URIError("bad"); }, get length() { L("badLength"); throw new SyntaxError("len"); } };`,
    `function near(x) { return x ? +x.toPrecision(14) : x; }`,
    `function f2(a, b) { "use strict"; L("f2", typeof this, arguments.length); return b; }`,
    `function* gen() { try { yield 1; yield 2; yield 3; } finally { L("fin"); } }`,
    `function IT(n) { var i = 0; return { [Symbol.iterator]() { L("iter"); return this; }, get next() { L("get next"); return () => { L("next"); return { done: i >= n, value: i++ }; }; }, get return() { L("get return"); return () => { L("return"); return {}; }; } }; }`,
    `function P2(o) { return new Proxy(o, new Proxy({}, { get(t, trap) { return (...a) => { L(String(trap) + (trap === "ownKeys" || trap === "apply" || typeof a[1] === "object" || a[1] === undefined ? "" : ":" + String(a[1]))); return Reflect[trap](...a); }; } })); }`,
    `function gone() { var b = new ArrayBuffer(8); b.transfer(); return b; }`,
    `function sparse() { var a = [1, 2]; a[5000] = 3; return a; }`,
    `function show(x) { if (x instanceof Error) return x.constructor.name + ":" + x.name; if (x instanceof Promise) return "promise"; if (x !== null && typeof x === "object" && typeof x.next === "function" && Symbol.iterator in x) { var o = []; for (var i = 0; i < 5; i++) { var s = T(() => x.next()); o.push(S(s, 1)); if (!s || s.done !== false) break; } return "it(" + o.join() + ")"; } return S(x, 1); }`,
    `function run(t, make, ...steps) { LOG = []; var o = T(make), out = []; for (var f of steps) { var v; try { v = f(o); out.push(show(v)); } catch (e) { out.push("!" + e.name); } } var end = T(() => show(o)); P(t, ...[out.join(" ; "), String(end), LOG.join()].map((s) => s.replaceAll("Coordinated Universal Time", "UTC").slice(0, 500))); }`,
  ];
  for (let i = 0; i < 16; i++) {
    const m = r.pick(METHODS), typed = /Array$/.test(m.owner) && m.owner !== "Array";
    const kinds = typed ? RECEIVERS.Typed : RECEIVERS[m.owner === "AggregateError" ? "Error" : m.owner] ?? RECEIVERS.Object;
    const receiver = wrap((r.chance(0.88) ? r.pick(kinds) : any()).replace(/\bT\b/g, typed ? m.owner : "Int16Array"));
    const steps = r.list(r.range(1, 3), () => {
      const call = r.weighted([
        [m.protos.length ? 8 : 0, () => { const k = r.pick(m.protos), d = Object.getOwnPropertyDescriptor(globalThis[m.owner].prototype, k); return d && d.get ? `Reflect.get(${m.owner}.prototype, ${typeof k === "symbol" ? k.description : JSON.stringify(k)}, o)` : `${m.owner}.prototype${key(k)}.call(o${((a) => (a ? ", " + a : ""))(/[sS]ort/.test(String(k)) ? r.pick(["", "undefined", "null", "(a, b) => b - a", "(a, b) => a - b", "1", "() => { throw new RangeError(); }"]) : args())})`; }],
        [m.statics.length ? (m.protos.length ? 2 : 8) : 0, () => { const k = r.pick(m.statics), f = globalThis[m.owner][k]; if (typeof f !== "function") return `${m.owner}${key(k)}`; const rest = args(), call = `${m.owner}${key(k)}(${r.chance(0.6) ? `o${rest ? ", " + rest : ""}` : rest})`; return m.owner === "Math" && ROUNDED.test(k) ? `near(${call})` : call; }],
        [/^(Math|JSON|Reflect|Atomics|Date|Function|Proxy)$/.test(m.owner) ? 0 : 1.5, () => (/^(Symbol|BigInt|Iterator)$/.test(m.owner) || r.chance(0.3) ? `${m.owner}(${args()})` : `new ${m.owner}(${args()})`)],
        [m.owner === "Iterator" ? 6 : 0, () => `o.${r.pick(HELPERS)}(${args()})`],
      ]);
      return `(o) => ${call()}`;
    });
    out.push(`run(${i}, () => ${receiver}, ${steps.join(", ")});`);
  }
  return out.join("\n");
}
