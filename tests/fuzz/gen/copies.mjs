const HEAD = `const wide = (n, f) => { const o = {}; for (let i = 0; i < n; i++) o["w" + i] = f(i); return o; };
const thin = (o, k) => { delete o[k]; return o; };
const D = (o) => { if (o === null || typeof o !== "object" && typeof o !== "function") return o; const d = Reflect.ownKeys(o).map((k) => { const p = Object.getOwnPropertyDescriptor(o, k); return String(k) + (p.writable ? "w" : "") + (p.enumerable ? "e" : "") + (p.configurable ? "c" : "") + ("value" in p ? S(p.value, 2) : (p.get ? "G" : "") + (p.set ? "S" : "")); }).join(); return d.length > 300 ? [d.length, d.slice(0, 100), d.slice(-100)] : d; };`;
const SOURCES = ["{ a: 1, b: { c: 2 }, d: 'x' }", "{}", "wide(N, (i) => i)", "wide(N, (i) => ({ i }))", "thin(wide(N, (i) => [i]), 'w1')", "{ 3: 'c', 1: 'a', x: 1, 100000: 5 }", "{ [Symbol.iterator]: 1, q: 2, [Symbol.for('z')]: 3 }", "{ get g() { return { n: 1 }; }, set s(v) {}, p: 1 }", "{ a: 1, get g() { throw new RangeError; }, z: 1 }", "Object.defineProperties({ v: 1 }, { h: { value: 1 }, e: { value: 2, enumerable: true } })", "[1, , 3, { q: 1 }]", "JSON.parse('{\"__proto__\":{\"evil\":1},\"a\":1}')", "'h\\u00e9'", "5", "null", "undefined", "Object.assign(function () {}, { k: 1 })", "new Proxy({ a: 1, b: 2 }, {})", "new Proxy(wide(N, (i) => i), { getOwnPropertyDescriptor(t, k) { return k === 'w2' ? undefined : Reflect.getOwnPropertyDescriptor(t, k); } })", "new Uint16Array([1, 2])", "Object.freeze({ a: { a: 1 }, w2: 5 })", "new (class { a = 1; b = 2; #c = 3; })", "Object.create({ up: 1 }, { own: { value: 1, enumerable: true } })", "{ get a() { delete this.b; this.late = 1; return 1; }, b: 2, c: 3 }", "(function () { return arguments; })(1, 2)", "new Map([[1, 2]])", "/x/g"];
const TARGETS = ["{}", "{ z: 0, a: 9 }", "Object.create({ set a(v) { P('set a', v); }, get x() { return 1; } })", "Object.create(Object.freeze({ a: 1, w3: 2 }))", "Object.create(null)", "Object.freeze({ a: 1 })", "Object.seal({ a: 1 })", "Object.preventExtensions({ b: 1 })", "[7]", "thin(wide(N, (i) => i), 'w3')", "new (class { constructor() { this.k = 1; } })", "{ set w5(v) { P('w5', v); }, set a(v) { P('a', v); } }", "Object.defineProperty({}, 'w4', { value: 1, configurable: true })", "function () {}", "new Uint8Array(0)", "new Proxy({}, {})"];

export function copies(r) {
  const out = [HEAD], fill = (t) => t.replaceAll("N", String(r.pick([3, 6, 7, 20, 64, 100, 700]))), source = () => fill(r.pick(SOURCES)), target = () => fill(r.pick(TARGETS));
  const key = () => r.pick(["a", "b", "w0", "w1", "w5", "['w' + 2]", "[1]", "x", "g", "[Symbol.iterator]"]);
  for (let i = 0; i < 24; i++) {
    const make = r.weighted([
      [3, () => `Object.assign(${target()}, ${r.list(r.range(1, 3), source).join(", ")})`],
      [4, () => `({ ${r.list(r.range(1, 4), () => r.weighted([[3, () => `...${source().replace(/^(function|class)/, "($1")}`], [1, () => `${key()}: ${r.pick(["1", "{ in: 1 }", "'t'"])}`], [0.3, () => "m() {}"]])()).join(", ")} })`],
      [3, () => { const keys = [...new Set(r.list(r.int(4), key))]; return `(({ ${keys.map((k, j) => `${k}: v${j}${r.chance(0.3) ? " = 'none'" : ""}, `).join("")}...rest }) => [${keys.map((_, j) => `v${j}, `).join("")}D(rest)])(${source()})`; }],
      [1, () => `Object.${r.pick(["entries", "values", "keys", "getOwnPropertyNames"])}(${source()}).length`], [0.7, () => `Object.fromEntries(Object.entries(${source()}))`], [0.7, () => `Object.defineProperties(${target()}, Object.getOwnPropertyDescriptors(${source()}))`],
    ])();
    out.push(`for (let i = 0; i < ${r.pick([1, 1, 3])}; i++) P(${i}, T(() => { const o = ${make}; if (typeof o !== "object" || o === null) return o; const before = D(o); T(() => { ${r.pick(["o.more = 1", "delete o.w5", "o.a = { new: 1 }", "Object.freeze(o)", "o[7] = 7"])}; }); return [before, D(o), D({ ...o })]; }));`);
  }
  return out.join("\n");
}
