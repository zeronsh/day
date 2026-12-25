const STARTS = ["Array.from({ length: N }, (_, i) => i)", "Array.from({ length: N }, (_, i) => ({ i }))", "Array.from({ length: N }, (_, i) => i / 2)", "holed(N)", "sparse(N)", "Object.defineProperty(ints(N), 1, { value: 'ro', writable: false, configurable: true })", "watched(N)", "Object.assign(ints(N), { p: 1, q: 2, length: N + 3 })", "{ __proto__: null, 0: 'a', 2: 'b', length: N }", "Object.assign({}, ints(N), { length: N })", "Object.seal(ints(N))", "Object.preventExtensions(holed(N))", "Object.freeze(holed(N))", "Object.defineProperty(ints(N), 'length', { writable: false })", "Sub.from(ints(N))", "[]", "new Array(N)", "Object.setPrototypeOf(holed(N), { __proto__: A, 0: 'low', 3: 'deep' })", "(function () { return arguments; })(...holed(N))", "new Proxy(holed(N), {})", "'text\\u{1f600}'", "new Uint8Array(ints(N))"];
const HEAD = `const A = Array.prototype;
class Sub extends Array {}
function ints(n) { return Array.from({ length: n }, (_, i) => i); }
function holed(n) { const a = ints(n); for (let i = 0; i < n; i += 3) delete a[i]; return a; }
function sparse(n) { const a = [1, 2]; a[5000 + n] = "far"; for (let i = 0; i < n; i++) a[i * 37] = "s" + i; return a; }
function watched(n) { const a = ints(n); let h = 5; return Object.defineProperty(a, 2, { get() { return h; }, set(v) { h = v; }, enumerable: true, configurable: true }); }
function V(a) { if (a === null || typeof a !== "object") return a; const k = Object.keys(a); return [a.length, k.length > 30 ? [k.length, ...k.slice(0, 5), ...k.slice(-5)].join() : k.map((i) => i + ":" + S(a[i], 2)).join(" ")]; }`;

const at = (r) => String(r.weighted([[6, r.range(0, 6)], [2, -r.range(1, 6)], [1, "a.length >> 1"], [1, "a.length - 1"], [0.5, r.pick([64, 1000, "Infinity", "NaN", "undefined", "1.5"])]]));
const value = (r) => r.pick(["'v'", "{ o: 1 }", "7", "-0", "undefined", "1.5", "[1, , 2]", "null", "'10'"]);
const values = (r) => r.list(r.weighted([[4, r.int(4)], [1, r.range(5, 12)], [0.3, 70]]), () => value(r)).join(", ");
const called = (r) => { const names = ["v", "i", "o", "p", "q", "r"].slice(0, r.range(0, 6)); return `function (${names.join(", ")}) { ${r.chance(0.2) ? `if (++calls === ${r.range(1, 6)}) { ${r.pick(["a.length = 1", "A.push.call(a, 'late')", "delete a[3]", "A.shift.call(a)", "a[90] = 'far'", "throw new RangeError", "a.length = 0"])}; } ` : ""}return ${r.pick([names[0] ?? "arguments[0]", "arguments.length > 2 && true", names[1] ?? "1", names[4] ?? "[arguments[1]]", "this === undefined", "arguments[0] < 3", "1"])}; }`; };

const STEPS = [
  [2, (r) => `A.push.call(a, ${values(r)})`], [1.5, () => "A.pop.call(a)"], [1.5, () => "A.shift.call(a)"], [1.5, (r) => `A.unshift.call(a, ${values(r)})`],
  [3, (r) => `A.${r.pick(["splice", "splice", "toSpliced"])}.call(a, ${at(r)}, ${r.pick([0, 1, 2, 5, "a.length"])}, ${values(r)})`.replace(/, \)$/, ")")], [0.7, (r) => `A.${r.pick(["reverse", "toReversed", "keys", "values", "entries", "flat"])}.call(a)`],
  [1, (r) => `A.fill.call(a, ${value(r)}, ${at(r)}, ${at(r)})`], [1, (r) => `A.copyWithin.call(a, ${at(r)}, ${at(r)}, ${at(r)})`], [1, (r) => `A.${r.pick(["sort", "toSorted"])}.call(a${r.pick(["", "", ", (x, y) => (String(x) < String(y) ? 1 : String(x) > String(y) ? -1 : 0)", ", () => 0"])})`],
  [0.7, (r) => `A.with.call(a, ${at(r)}, ${value(r)})`], [1.5, (r) => `A.slice.call(a, ${at(r)}, ${at(r)})`], [1, (r) => `A.concat.call(${r.pick(["a, a", "a, [1, , 2], 5", "[1], a, a", "[], a"])})`], [0.7, (r) => `A.join.call(a, "-").slice(0, 60)`],
  [1, (r) => `A.${r.pick(["indexOf", "lastIndexOf", "includes"])}.call(a, ${value(r)}${r.chance(0.5) ? `, ${at(r)}` : ""})`], [0.5, (r) => `A.at.call(a, ${at(r)})`],
  [3, (r) => `A.${r.pick(["map", "filter", "forEach", "some", "every", "find", "findIndex", "findLast", "findLastIndex", "flatMap"])}.call(a, ${called(r)})`], [1, (r) => `A.${r.pick(["reduce", "reduceRight"])}.call(a, ${called(r)}${r.chance(0.5) ? ", 0" : ""})`],
  [1.5, (r) => `a.length = ${r.pick([0, 1, 3, 8, "a.length + 7", "a.length - 1", 70, 5000, -1])}`], [1, (r) => `delete a[${at(r)}]`], [2, (r) => `a[${r.pick([0, 1, 2, 5, "a.length", "a.length + 3", "a.length + 60", "a.length + 5000", 4294967295, "'x'"])}] = ${value(r)}`],
  [1, (r) => `Object.defineProperty(a, ${r.pick([0, 3, "a.length", 200])}, { ${r.pick(["value: 'd', writable: true, enumerable: true, configurable: true", "value: 'ro', configurable: true", "get() { return 'g'; }, configurable: true", "value: 'fixed'", "enumerable: false"])} }) === a`],
  [0.2, (r) => `Object.${r.pick(["freeze", "seal", "preventExtensions"])}(a) === a`], [1, (r) => r.pick(["[...a]", "{ ...a }", "Object.entries(a)", "Array.from(a)", "Math.max(...a)", "(([x, , ...y]) => [x, y])(a)", "new Set(a).size", "JSON.stringify(a).length", "structuredCloneless", "Reflect.ownKeys(a).length", "a[-1]", "a[1.5]", "a['01']"].filter((x) => x !== "structuredCloneless"))],
  [1.5, (r) => { const T = `${r.pick(["Int8", "Uint8", "Uint8Clamped", "Int16", "Uint16", "Int32", "Uint32", "Float16", "Float32", "Float64"])}Array`; return r.pick([`new ${T}(a)`, `new ${T}(a)`, `${T}.from(a)`, `${T}.from(a, (x) => x)`, `${T}.of(...a)`, `(() => { const t = new ${T}(6000); t.set(a, ${r.int(5)}); return t; })()`, `new ${T}(Object(a), 0, 2)`]); }],
  [1, (r) => r.pick(["(function () { return arguments; }).apply(null, a)", "((...r) => r).apply(null, a)", "((x, y, ...r) => [x, y, r.length, r]).call(null, ...a)", "Reflect.construct(function (...r) { this.r = r; }, a).r", "new Array(...a)", "Array.of(...a)", "[0, ...a, , ...a]", "Array.from(a, (x) => x)", "A.concat.apply([], a)", "String.fromCharCode.apply(null, a).length", "String.raw({ raw: a }, 1, 2).length", "[1, 2].flatMap(() => a)", "[a, [a]].flat(2)", "Object.values(a)", "Object.assign([], a)", "[...Iterator.from(a).take(9)]", "Object.keys(Object.groupBy(a, (x) => typeof x))", "new Map(A.entries.call(a)).size", "new Set(a).union(new Set([1])).size", "((...r) => r).bind(null, ...a)()", "JSON.stringify(a)?.slice(-40)"])],
  [0.3, () => "Object.setPrototypeOf(a, { __proto__: A, 1: 'one', 4: 'four' }) === a"],
];

export function steps(r) {
  const out = [HEAD], strict = r.chance(0.5);
  if (r.chance(0.15)) out.push(`${r.pick(["A", "Object.prototype"])}[${r.int(6)}] = "above";`);
  for (let i = 0; i < 14; i++) {
    const start = r.pick(STARTS).replaceAll("N", String(r.weighted([[6, r.int(9)], [2, 17], [1, 64], [0.5, 300]])));
    out.push(`(function () { ${strict ? "'use strict'; " : ""}let calls = 0; const a = ${start};`);
    for (let k = r.range(3, 9); k > 0; k--) { const step = r.weighted(STEPS)(r); out.push(`  P(${i}, T(() => V(${step})));`); }
    out.push(`  P(${i}, V(a)); })();`);
  }
  return out.join("\n");
}
