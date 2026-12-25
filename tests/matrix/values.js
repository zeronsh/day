Date.prototype.toString = function () { return "D" + this.getTime(); };
const long = "abcdefghijklmnopqrstuvwxyz0123456789";
const rope = (a, b) => { let s = a; for (let i = 0; i < 40; i++) s += b; return s; };
const reps = {
  undef: () => undefined, nul: () => null, tru: () => true, zero: () => 0, neg0: () => -0, one: () => 1, three: () => 3, m1: () => -1, half: () => 1.5, nan: () => NaN, inf: () => Infinity, big32: () => 4294967295, max31: () => 2147483647, min31: () => -2147483648, safe: () => 9007199254740991,
  empty: () => "", ch: () => "a", wch: () => "ж", astral: () => "😀", short: () => "abc", num: () => "12", rope: () => rope(long + long, "xy"), wrope: () => rope("жук", "ab"), slice: () => (long + long + long).slice(3, 90), wslice: () => ("жук" + long + long).slice(1, 73), lone: () => "a\ud800b", asciiw: () => ("ж" + long + long).slice(1), numw: () => ("ж" + "7".repeat(70)).slice(1), blankw: () => ("ж" + " ".repeat(68) + "12").slice(1), latinw: () => ("ж" + "é".repeat(70)).slice(1),
  big0: () => 0n, big1: () => 1n, bigneg: () => -5n, bignum: () => 123456789012345678901234567890n, sym: () => Symbol.for("q"), symit: () => Symbol.iterator,
  arr: () => [3, 1, 2], arr0: () => [], holey: () => [1, , 3], dbl: () => [1.5, -0, NaN], mixed: () => ["b", 2, { a: 1 }, null], pairs: () => [["a", 1], ["b", 2]], sparse: () => { const a = [1, 2]; a[2000] = 3; return a; }, hollow: () => new Array(3000), frozen: () => Object.freeze([2, 1]), sealed: () => Object.seal([2, 1]), getter: () => Object.defineProperty([1, 2, 3], 1, { get() { return 9; }, configurable: true }), rolen: () => Object.defineProperty([1, 2], "length", { writable: false }), sub: () => new (class S extends Array {})(4, 5, 6), nested: () => [1, [2, [3, [4]]]], moved: () => { const a = [1, 2, 3, 4, 5, 6, 7, 8]; a.shift(); a.shift(); return a; }, strs: () => ["x", "y", "x"], big: () => Array.from({ length: 200 }, (_, i) => i * 7 % 13),
  args: () => (function () { return arguments; })(1, 2, 3), sargs: () => (function (a, b) { arguments[1] = 7; a = 5; return arguments; })(1, 2, 3), like: () => ({ length: 3, 0: "p", 2: "q" }), likebad: () => ({ length: -1, 0: 1 }), obj: () => ({ a: 1, b: 2 }), idx: () => ({ 2: "c", 1: "b", z: 0 }), dict: () => { const o = {}; for (let i = 0; i < 70; i++) o["k" + i] = i; delete o.k5; return o; }, nullp: () => ({ __proto__: null, x: 1 }), acc: () => ({ get a() { return 5; }, set a(v) {} }), prim: () => ({ valueOf() { return 2; }, toString() { return "two"; } }), iter: () => ({ *[Symbol.iterator]() { yield 1; yield [2, 3]; } }), thrower: () => ({ get length() { throw new RangeError("x"); }, valueOf() { throw new EvalError("y"); }, get [Symbol.iterator]() { throw new URIError("z"); } }), frozeno: () => Object.freeze({ a: 1 }),
  proxy: () => new Proxy({ a: 1, length: 2, 0: 8 }, {}), proxya: () => new Proxy([1, 2, 3], {}), proxyf: () => new Proxy(function (x) { return x; }, {}),
  fn: () => function (x, y) { return x; }, arrow: () => (x) => x === 2, cmp: () => (a, b) => (a < b ? 1 : a > b ? -1 : 0), bound: () => function () { return this; }.bind(5, 1), cls: () => class K { static s = 1; m() {} }, gen: () => function* () { yield 1; }, asy: () => async () => 1, native: () => Math.max, genobj: () => (function* () { yield 1; yield 2; })(),
  map: () => new Map([["a", 1], [2, "b"], [NaN, 0]]), mapdel: () => { const m = new Map([[1, 1], [2, 2], [3, 3]]); m.delete(1); return m; }, map0: () => new Map(), set: () => new Set([1, "a", 3]), setdel: () => { const s = new Set([1, 2, 3, 4]); s.delete(1); s.delete(3); return s; }, wm: () => new WeakMap(), ws: () => new WeakSet(), wr: () => new WeakRef([1]), setlike: () => ({ size: 2, has: (x) => x === 1, keys: () => [1, 9].values() }),
  mapit: () => new Map([[1, 2], [3, 4]]).entries(), setit: () => new Set([5, 6]).values(), arrit: () => [7, 8].values(), strit: () => "a😀"[Symbol.iterator](), help: () => [1, 2, 3].values().map((x) => x * 2), mall: () => "aXbX".matchAll(/X/g), doneit: () => { const i = [1].values(); i.next(); i.next(); return i; },
  re: () => /b(c)?/, reg: () => { const r = /[a-z]/g; r.lastIndex = 1; return r; }, rey: () => /a/y, reu: () => /(?<n>\p{L})/dgu, date: () => new Date(86400000 * 1.5), baddate: () => new Date(NaN), err: () => Object.assign(new TypeError("m"), { code: 5 }),
  prom: () => Promise.resolve(1), boxs: () => Object("abc"), boxn: () => Object(7), boxb: () => Object(false), boxy: () => Object(Symbol.for("b")), boxbig: () => Object(9n),
  u8: () => new Uint8Array([3, 1, 2]), u8c: () => new Uint8ClampedArray([300, 1]), f64: () => new Float64Array([1.5, NaN, -0]), f32: () => new Float32Array([1.1, 2]), i32: () => new Int32Array([5, -5, 7]).subarray(1), big64: () => new BigInt64Array([3n, -1n]), f16: () => new Float16Array([1, 2]), ab: () => new Uint8Array([1, 2, 3, 4, 5, 6, 7, 8]).buffer, rab: () => new ArrayBuffer(8, { maxByteLength: 16 }), track: () => { const b = new ArrayBuffer(8, { maxByteLength: 16 }), t = new Uint16Array(b, 2); b.resize(12); return t; }, oob: () => { const b = new ArrayBuffer(8, { maxByteLength: 16 }), t = new Uint8Array(b, 4, 4); b.resize(4); return t; }, detached: () => { const t = new Uint8Array(8); t.buffer.transfer(); return t; }, dv: () => new DataView(new ArrayBuffer(8), 1), sab: () => new SharedArrayBuffer(8), u80: () => new Uint8Array(0), u8big: () => new Uint8Array(100).fill(65),
};
const names = Object.keys(reps);
function say(v, d = 0) {
  switch (typeof v) {
    case "string": return v.length > 60 ? "s" + v.length + JSON.stringify(v.slice(0, 20) + v.slice(-20)) : JSON.stringify(v);
    case "number": return Object.is(v, -0) ? "-0" : Number.isSafeInteger(v) ? String(v) : String(+v.toPrecision(13));
    case "bigint": { const s = String(v); return s.length > 60 ? "n" + s.length + s.slice(0, 20) : s + "n"; }
    case "symbol": return "sym";
    case "function": return "fn" + (typeof v.length === "number" ? v.length : "?");
    case "undefined": return "u"; case "boolean": return v ? "T" : "F";
  }
  if (v === null) return "null";
  if (d > 2) return "..";
  const tag = Object.prototype.toString.call(v);
  if (v instanceof Error) return "E:" + v.name;
  if (v instanceof Promise) return "promise";
  if (tag === "[object Date]") return "D" + Date.prototype.getTime.call(v);
  let s = tag.slice(8, -1);
  if (v instanceof Map || v instanceof Set) { let k = 0; try { for (const e of (v instanceof Map ? Map.prototype.entries : Set.prototype.values).call(v)) { if (k++ > 8) break; s += say(e, d + 1) + "|"; } } catch (e) { s += e.name; } }
  if (v instanceof ArrayBuffer) return s + v.byteLength + "[" + (v.detached ? "" : new Uint8Array(v)) + "]";
  if (typeof v.next === "function" && d < 2 && !(Object.hasOwn(v, "next"))) { for (let k = 0; k < 5; k++) { let r; try { r = v.next(); } catch (e) { s += e.name; break; } s += say(r?.value, d + 1) + (r?.done ? "." : ";"); if (r?.done) break; } }
  let keys = Reflect.ownKeys(v), k = 0;
  if (keys.length > 12) { s += "#" + keys.length; keys = keys.slice(0, 5).concat(keys.slice(-5)); }
  for (const key of keys) { if (key === "stack" || key === "message") continue; const p = Reflect.getOwnPropertyDescriptor(v, key); if (!p) continue; s += "," + String(key) + (p.writable === false ? "=" : ":") + (p.enumerable ? "" : "~") + ("value" in p ? say(p.value, d + 1) : "acc"); }
  return s;
}
const hash = (s) => { let h = 5381; for (let i = 0; i < s.length; i++) h = (Math.imul(h, 33) ^ s.charCodeAt(i)) >>> 0; return h.toString(36); };
const part = (n) => { let h = 7; for (let i = 0; i < n.length; i++) h = (h * 31 + n.charCodeAt(i)) % 65521; return h % PARTS === PART; };
function row(name, t, calls) {
  if (ONLY && ONLY !== name + "\t" + t) return;
  const parts = [];
  for (const [label, call] of calls()) {
    let r; const me = reps[t]();
    try { r = say(call(me)); } catch (e) { r = "!" + (e?.name ?? say(e)); }
    try { r += " " + say(me); } catch (e) { r += " ?" + e?.name; }
    if (ONLY) print(name + "\t" + t + "\t" + label + "\t" + r.replaceAll("\n", " ").toWellFormed()); else parts.push(r);
  }
  if (!ONLY) print(name + "\t" + t + "\t\t" + hash(parts.join("\n")));
}
