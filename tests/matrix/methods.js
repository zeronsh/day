const roots = [Object, Function, Array, String, Number, Boolean, Symbol, BigInt, Map, Set, WeakMap, WeakSet, WeakRef, RegExp, Date, Error, AggregateError, Promise, ArrayBuffer, SharedArrayBuffer, DataView, Iterator, Object.getPrototypeOf(Uint8Array), Uint8Array, Float32Array, BigInt64Array, Uint8ClampedArray];
const targets = [];
const skip = new Set(["Object.getPrototypeOf", "Reflect.getPrototypeOf", "Object.getOwnPropertyDescriptors", "Atomics.isLockFree", "Math.random", "Date.now", "Array.fromAsync", "Atomics.wait", "Atomics.waitAsync", "Atomics.pause"]);
const add = (path, o) => { for (const key of Reflect.ownKeys(o)) { const d = Reflect.getOwnPropertyDescriptor(o, key), n = path + "." + String(key); if (skip.has(n) || key === "constructor") continue; for (const [w, f] of [["", d.value], ["get ", d.get], ["set ", d.set]]) if (typeof f === "function") targets.push([w + n, f]); } };
for (const c of roots) { const n = c.name; targets.push([n, c]); targets.push(["new " + n, (...a) => new c(...a)]); add(n, c); add(n + ".prototype", c.prototype); }
for (const n of ["Math", "JSON", "Reflect", "Atomics"]) add(n, globalThis[n]);
for (const [n, o] of [["arrit", [].values()], ["mapit", new Map().keys()], ["setit", new Set().keys()], ["strit", ""[Symbol.iterator]()], ["mall", "".matchAll(/a/g)], ["help", [].values().map((x) => x)], ["genobj", (function* () {})()]]) { const p = Object.getPrototypeOf(n === "genobj" ? Object.getPrototypeOf(o) : o); add(n + ".prototype", p); }
for (const n of ["parseInt", "parseFloat", "isNaN", "isFinite", "encodeURIComponent", "decodeURIComponent", "encodeURI", "decodeURI", "escape", "unescape"]) targets.push([n, globalThis[n]]);
targets.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
const local = /toLocale|localeCompare|toString$|Date.*String$|Date\.parse|Date\.UTC|get.*(Hours|Day|Date|Month|FullYear|Year|Minutes|TimezoneOffset)|prepareStackTrace|captureStackTrace|stackTraceLimit|Error\.isError|^Function|^new Function|^Date$|__proto__|Function\.prototype\.(arguments|caller)|^RegExp\.|^get RegExp\.|^set RegExp\./;
const lists = [];
const first = ["undef", "zero", "one", "m1", "half", "big32", "max31", "short", "ch", "rope", "wslice", "asciiw", "numw", "slice", "text17", "wtext64", "text1025", "ints17", "reals9", "words1025", "keys33", "keys129", "set33", "map129", "bytes65", "wide64", "wide700", "bignum", "big1", "arr", "sparse", "holey", "like", "obj", "iter", "arrow", "cmp", "native", "bound", "set", "setdel", "map", "re", "reg", "reu", "u8", "track", "f64", "ab", "rab", "proxya", "args", "sym", "prim", "thrower", "genobj", "strs", "pairs", "getter", "dict", "arrit", "setlike"];
lists.push([]); for (const a of first.filter((x) => reps[x])) lists.push([a]);
for (const l of [["one", "three"], ["m1", "one"], ["zero", "short"], ["zero", "zero", "short"], ["three", "one", "arr"], ["ch", "rope"], ["re", "arrow"], ["reg", "short"], ["u8", "one"], ["sparse", "one"], ["arr", "three"], ["arrow", "arr"], ["cmp", "zero"], ["one", "sparse"], ["ab", "zero", "three"], ["short", "prim"], ["short", "acc"], ["fn", "sparse"], ["fn", "undef", "sparse"], ["undef", "args"], ["undef", "sparse"], ["undef", "hollow"], ["cls", "sparse"], ["max31", "three"], ["zero", "big32", "short"], ["m1", "m1", "one", "one"], ["zero", "bignum", "one"], ["zero", "big1", "tru"], ["one", "half", "tru"]]) lists.push(l);
const iterators = new Set(["mapit", "setit", "arrit", "strit", "help", "mall", "doneit", "genobj"]);
const uneven = new Set(["arrow", "fn", "native", "bound", "proxyf"]);
const huge = (x) => /max31|big32|safe/.test(x);
function fits(name, t, l) {
  if (/repeat|padStart|padEnd|ArrayBuffer|BigInt.as|resize|grow|transfer/.test(name) && l.some(huge)) return false;
  if (/^Array|^new (Array|Uint8|Float|BigInt64)|Array|Iterator|Reflect|String.raw|fill|join/.test(name) && (l.some(huge) || huge(t))) return false;
  if (name === "new Date" && l.length === 0 || /sort|Sorted/.test(name) && uneven.has(l[0])) return false;
  if (/drop|take/.test(name) && l[0] === "numw") return false;
  if (/includes|join/.test(name) && iterators.has(t)) return false;
  return !(/\.set$/.test(name) && (t === "big64" || l[0] === "big64"));
}
