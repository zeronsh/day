const source = require("text:core-js-bundle/index.js");

module.exports = async function () {
  const saved = {}, native = { Promise, Map, Set, WeakMap, Symbol, RegExp };
  for (const [holder, names] of [[Array.prototype, ["at", "flat", "flatMap", "includes", "find", "findLast", "copyWithin", "fill", "toSorted", "toSpliced", "with"]], [Array, ["from", "of", "fromAsync"]], [Object, ["entries", "values", "fromEntries", "groupBy", "assign", "hasOwn"]], [String.prototype, ["padStart", "padEnd", "at", "matchAll", "replaceAll", "trimStart", "codePointAt", "normalize", "isWellFormed", "repeat", "startsWith"]], [String, ["raw", "fromCodePoint"]], [Number, ["parseFloat", "isInteger", "EPSILON"]], [Math, ["hypot", "cbrt", "expm1", "log1p", "fround", "sinh", "trunc", "clz32", "sign", "asinh"]], [globalThis, ["Promise", "Map", "Set", "WeakMap", "WeakSet", "Iterator", "AsyncIterator", "atob", "btoa", "queueMicrotask", "globalThis", "DOMException"]], [Reflect, Object.getOwnPropertyNames(Reflect)], [JSON, ["rawJSON", "isRawJSON"]]])
    for (const n of names) { const d = Object.getOwnPropertyDescriptor(holder, n); if (d && d.configurable) { saved[n] = 1; delete holder[n]; } }
  (0, eval)(source);
  show("removed", Object.keys(saved).length > 60);
  const { Promise: P, Map: M, Set: S, WeakMap: W } = globalThis;
  show("replaced", [P !== native.Promise, M !== native.Map, S !== native.Set, W !== native.WeakMap]);
  show("arrays", [[1, [2, [3, [4]]]].flat(Infinity), [3, 1, 2].toSorted(), [1, 2, 3].with(1, 9), [1, 2, 3, 4].toSpliced(1, 2, "x"), Array.from({ length: 3 }, (_, i) => i * i), Array.from(new S("hello")), [1, 2, 3, 4, 5].copyWithin(0, 3), [5, 1, 4].findLast((x) => x > 3), [NaN].includes(NaN), [1, 2].flatMap((x) => [x, x])]);
  const big = Array.from({ length: 2000 }, (_, i) => ({ k: (i * 7919) % 101, i })).sort((a, b) => a.k - b.k);
  show("stable", big.every((x, i) => !i || big[i - 1].k < x.k || big[i - 1].i < x.i));
  const map = new M();
  for (let i = 0; i < 3000; i++) map.set(i % 3 ? i : "s" + i, i);
  for (let i = 0; i < 3000; i += 2) map.delete(i);
  show("map", [map.size, [...map.keys()].slice(0, 6), map.get("s3"), new M([[NaN, 1]]).get(NaN), [...new S([3, 1, 3]).union(new S([9]))], M.groupBy([1, 2, 3], (x) => x % 2).get(1)]);
  const key = Object.freeze({}), weak = new W([[key, 5]]);
  show("weak", [weak.get(key), weak.has({}), weak.delete(key), weak.has(key)]);
  show("objects", [Object.fromEntries(new M([["a", 1]])), Object.groupBy("banana", (c) => c), Object.entries({ x: 1, y: 2 }), Reflect.ownKeys({ b: 1, a: 2, 1: 3 }), Reflect.construct(Date, [0]).getTime()]);
  show("strings", ["x".padStart(5, "ab"), "abcabc".replaceAll("b", "$&$&"), [..."a1b22".matchAll(/\d+/g)].map((m) => m[0] + m.index), String.raw`a\n${1}`, String.fromCodePoint(128512, 97), "😀".codePointAt(0), "ab".at(-1), "  x ".trimStart(), "\ud800".isWellFormed()]);
  show("numbers", [(1.005).toFixed(2), (1e21).toFixed(2), (123.456).toPrecision(4), (0.00015).toExponential(1), Math.hypot(3, 4), Math.cbrt(27), Math.fround(5.05), Math.clz32(1), Math.sign(-3), Math.trunc(-4.7), Math.expm1(1e-10)]);
  const url = new URL("https://user:pa%20ss@EXAMPLE.com:8080/a/../b/./c?x=1&y=2&x=3#frag");
  url.searchParams.append("z", "é&=");
  url.pathname += "/d e";
  show("url", [url.href, url.origin, url.host, url.searchParams.getAll("x"), [...new URLSearchParams("a=1&b=%20+").entries()], new URL("../q", "http://h/a/b/c").href, new URL("http://[::1]:80/").host, new URL("http://1.2.777/").hostname]);
  for (const bad of ["nope", "http://a b", "http://[1"]) try { new URL(bad); show("bad url", "accepted"); } catch (e) { show("bad url", e.name); }
  const cyclic = { d: new Date(5), r: /x/gi, m: new M([[1, new S([2])]]), a: new Uint8Array([1, 2]), e: new RangeError("r") };
  cyclic.self = cyclic;
  const copy = globalThis.structuredClone(cyclic);
  show("clone", [copy.self === copy, copy.d.getTime(), String(copy.r), copy.m.get(1).has(2), copy.a.length, copy.e.name, copy.d !== cyclic.d]);
  show("base64", [btoa("hello\xff"), atob("aGVsbG8="), btoa("")]);
  const order = [];
  P.resolve().then(() => order.push(1)).then(() => order.push(3));
  queueMicrotask(() => order.push(2));
  show("all", [await P.all([1, P.resolve(2)]), await P.allSettled([P.reject(new Error("no")), 1]), await P.any([P.reject(1), 5]), await P.race([new P(() => {}), 7]), await P.try(() => 8)]);
  show("order", order);
  try { await P.any([P.reject(1)]); } catch (e) { show("aggregate", [e.name, e.errors]); }
  const p = P.withResolvers();
  p.resolve(P.resolve("w"));
  show("resolvers", await p.promise);
  show("iterators", [Iterator.from([1, 2, 3, 4]).filter((x) => x % 2).map((x) => x * 2).toArray(), [1, 2, 3].values().drop(1).toArray(), await Array.fromAsync([P.resolve(1), 2])]);
  show("chunks", [Iterator.range(0, 10, 3).toArray(), [1, 2, 3].uniqueBy ? [1, 1, 2].uniqueBy() : 0, Math.clamp ? Math.clamp(5, 1, 3) : 0]);
};
