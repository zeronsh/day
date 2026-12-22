import { PRIMS, small } from "./common.mjs";

const KEYS = ["a", "b", "c", "m", "x"];

export function ic(r) {
  const out = [], val = () => r.weighted([[6, small(r)], [1, `"s${r.int(9)}"`], [1, r.pick(PRIMS)], [0.5, "{}"]]);
  const key = () => r.pick(KEYS);
  const nObj = r.range(5, 9), nProto = r.range(2, 4), sloppy = r.chance(0.6);
  if (!sloppy) out.push(`"use strict";`);
  out.push(`class A { constructor(v) { this.a = v; this.b = 1; } m() { return "Am" + this.a; } get c() { return this.b; } }`);
  out.push(`class B extends A { constructor(v) { super(v); this.x = v; } m() { return "B" + super.m(); } }`);
  out.push(`function F(v) { this.x = v; if (v > 2) this.a = v; this.c = 3; }\nF.prototype.m = function () { return "Fm" + this.x; };`);
  out.push(`const Q = [${r.list(nProto, (i) => `{ ${r.some(KEYS, 0.4).map((k) => (k === "m" ? `m() { return "p${i}" + this.a; }` : `${k}: "p${i}${k}"`)).join(", ")} }`).join(", ")}];`);
  for (let i = 1; i < nProto; i++) if (r.chance(0.6)) out.push(`Object.setPrototypeOf(Q[${i}], Q[${i - 1}]);`);
  const make = () => r.weighted([
    [4, () => `{ ${r.shuffle(r.some(KEYS.filter((k) => k !== "m"), 0.6)).map((k) => `${k}: ${val()}`).join(", ")} }`],
    [3, () => `Object.create(Q[${r.int(nProto)}])`],
    [2, () => `new A(${r.range(0, 5)})`],
    [2, () => `new B(${r.range(0, 5)})`],
    [2, () => `new F(${r.range(0, 5)})`],
    [1, () => `{ __proto__: Q[${r.int(nProto)}], ${key()}: ${val()} }`],
    [0.7, () => `[1, 2, 3]`],
    [0.5, () => `function named(p, q) {}`],
    [0.3, () => `Object.create(null)`],
    [0.3, () => `new Proxy({ a: 1, x: 2 }, {})`],
    [0.3, () => `new Proxy({ b: 1 }, { get(t, k, o) { return typeof k === "string" ? "px" + k : undefined; }, set(t, k, v) { t[k] = v; return ${r.chance(0.7)}; } })`],
    [0.3, () => `new Map([[1, 2]])`],
    [0.2, () => `new Uint8Array(3)`],
    [0.2, () => r.pick([`"str"`, `5`, `true`, `Symbol.iterator`, `null`, `7n`])],
  ])();
  out.push(`const O = [\n  ${r.list(nObj, make).join(",\n  ")},\n];`);
  for (const k of KEYS) out.push(`function g_${k}(o) { return o.${k}; }`, `function s_${k}(o, v) { o.${k} = v; return o.${k}; }`, `function h_${k}(o) { return "${k}" in o; }`);
  out.push(`function call(o) { return o.m(); }`, `function len(o) { return o.length; }`, `function inc(o) { o.a++; o.b += 1; return o.a; }`, `function lit(v) { return { a: v, b: v, c: v }; }`);
  out.push(`function idx(o, k) { return o[k]; }`, `function put(o, k, v) { o[k] = v; return o[k]; }`);
  const some = r.some(KEYS, 0.7);
  out.push(`function look(o) {\n  const s = [];\n  for (let i = 0; i < 2; i++) {\n${[...some.map((k) => `g_${k}`), "call", "len", ...some.slice(0, 2).map((k) => `h_${k}`)].map((f) => `    try { s.push(${f}(o)); } catch (e) { s.push(E(e)); }`).join("\n")}\n  }\n  return s.map((v) => S(v, 2)).join();\n}`);
  out.push(`function sweep(n) { for (let i = 0; i < O.length; i++) P(n, i, look(O[i])); for (let i = 0; i < Q.length; i++) P(n, "q" + i, look(Q[i])); }`);
  out.push(`sweep("start");`);
  const o = () => (r.chance(0.7) ? `O[${r.int(nObj)}]` : r.weighted([[6, `Q[${r.int(nProto)}]`], [1, "A.prototype"], [1, "B.prototype"], [1, "F.prototype"], [0.4, "Object.prototype"], [0.1, "Function.prototype"], [0.15, "Array.prototype"], [0.15, "String.prototype"], [0.15, "Number.prototype"]]));
  const attrs = () => r.some(["writable", "enumerable", "configurable"], 0.6).map((a) => `, ${a}: true`).join("");
  const op = () => {
    const x = o(), k = key();
    return r.weighted([
      [4, () => `${x}.${k} = ${k === "m" ? `function () { return "n${r.int(99)}"; }` : val()}`],
      [3, () => `delete ${x}.${k}`],
      [2, () => `s_${k}(${x}, ${val()})`],
      [1.5, () => `Object.defineProperty(${x}, "${k}", { value: ${val()}${attrs()} })`],
      [1.5, () => `Object.defineProperty(${x}, "${k}", { get() { return "get${r.int(99)}"; }, ${r.chance(0.6) ? `set(v) { P("set ${k}", v); }, ` : ""}configurable: ${r.chance(0.8)} })`],
      [2, () => `Object.setPrototypeOf(${x}, ${r.weighted([[4, `Q[${r.int(nProto)}]`], [1, "null"], [1, "A.prototype"], [0.5, "new B(1)"], [0.5, "[]"]])})`],
      [0.5, () => `Object.${r.pick(["freeze", "seal", "preventExtensions"])}(${x})`],
      [0.7, () => `{ for (let i = 0; i < ${r.pick([5, 20, 70, 200])}; i++) ${x}["k" + i] = i; ${r.chance(0.7) ? `for (let i = 0; i < 200; i++) delete ${x}["k" + i];` : ""} }`],
      [1, () => `O[${r.int(nObj)}] = ${make()}`],
      [1, () => `inc(${x})`],
      [0.6, () => `Object.assign(${x}, { ${k}: ${val()}, ${key()}: ${val()} })`],
      [0.6, () => `${x}[${r.pick([`"${k}"`, "0", "Symbol.iterator", `"1"`, "-1"])}] = ${val()}`],
      [0.5, () => `Reflect.set(${x}, "${k}", ${val()}, ${o()})`],
      [0.4, () => `${x}.__proto__ = Q[${r.int(nProto)}]`],
      [0.5, () => `{ const f = (o) => { for (let i = 0; i < 6; i++) { P(o.${k}); if (i === ${r.range(1, 4)}) { ${op()}; } } }; f(${x}); }`],
      [0.4, () => `{ const f = (o, v) => { for (let i = 0; i < 5; i++) { o.${k} = v + i; if (i === ${r.range(1, 3)}) { ${op()}; } } P(o); }; f(${x}, 10); }`],
      [0.3, () => `F.prototype = ${r.pick([`Q[${r.int(nProto)}]`, "{ m() { return 'new'; } }"])}`],
      [0.4, () => `P(${x} instanceof ${r.pick(["A", "B", "F", "Object"])})`],
      [0.4, () => `{ const v = lit(${r.int(5)}); P(v); v.${k} = 1; delete v.a; P(v, lit(2)); }`],
      [0.4, () => `{ const s = []; for (const k in ${x}) { if (s.length < 12) s.push(k); } P(s); }`],
      [0.4, () => `P(O[${r.int(nObj)}])`],
    ])();
  };
  const n = r.range(4, 16);
  for (let i = 0; i < n; i++) {
    const s = r.list(r.range(1, 3), op).map((x) => `T(() => { ${x}; });`).join("\n");
    out.push(s, r.chance(0.8) ? `sweep(${i});` : `P(look(O[${r.int(nObj)}]));`);
  }
  out.push(`P(O.map((o) => S(o)));`);
  return out.join("\n");
}

export function globals(r) {
  const out = [], names = ["ga", "gb", "gc_", "gd", "ge"], strict = r.chance(0.3);
  if (strict) out.push(`"use strict";`);
  const kinds = Object.fromEntries(names.map((n) => [n, r.pick(["var", "let", "const", "func", "none", "none"])]));
  for (const n of names) {
    out.push(`function r_${n}() { return ${n}; }`, `function w_${n}(v) { ${n} = v; return ${n}; }`, `function t_${n}() { return typeof ${n}; }`, `function u_${n}() { return ${n}++; }`);
  }
  out.push(`function look(tag) { const s = []; for (let i = 0; i < 2; i++) { ${names.map((n) => `s.push(T(r_${n}), T(t_${n}));`).join(" ")} } P(tag, s.map((v) => S(v)).join()); }`, `look("tdz");`);
  for (const n of names) if (kinds[n] !== "none") out.push(kinds[n] === "func" ? `function ${n}() { return 1; }` : `${kinds[n]} ${n} = ${small(r)};`);
  out.push(`look("init");`);
  const g = r.pick(["globalThis"]);
  for (let i = r.range(8, 24); i > 0; i--) {
    const n = r.pick(names), v = r.pick([small(r), `"s"`, "null", "undefined"]);
    out.push(`P(T(() => ${r.weighted([
      [3, `w_${n}(${v})`],
      [2, `u_${n}()`],
      [3, `(${g}.${n} = ${v})`],
      [2, strict ? `Reflect.deleteProperty(${g}, "${n}")` : `delete ${g}.${n}`],
      [1.5, `(Object.defineProperty(${g}, "${n}", { get() { return "acc"; }, ${r.chance(0.5) ? `set(v) { P("gset", v); }, ` : ""}configurable: true }), 1)`],
      [1, `(Object.defineProperty(${g}, "${n}", { value: ${v}, writable: ${r.chance(0.5)}, configurable: true }), 1)`],
      [0.7, `"${n}" in ${g}`],
      [0.2, `(Object.prototype.${n} = ${v})`],
      [0.3, `delete Object.prototype.${n}`],
      [0.7, `(0, eval)("var ${n}; typeof ${n}")`],
      [0.5, `(0, eval)("${n} = 5; ${n}")`],
      [0.5, `new Function("return typeof ${n}")()`],
      [0.5, `{ for (let i = 0; i < 50; i++) ${g}["filler" + i] = i; }`],
      [0.4, `{ for (let i = 0; i < 50; i++) Reflect.deleteProperty(${g}, "filler" + i); }`],
    ])}));`, `look(${i});`);
  }
  return out.join("\n");
}

const LITS = (r) => r.weighted([
  [3, () => `[${r.list(r.range(0, 9), () => small(r)).join(", ")}]`],
  [2, () => `[${r.list(r.range(1, 9), () => r.range(-9, 99)).join(", ")}]`],
  [1.5, () => `[${r.list(r.range(1, 7), () => r.pick(["", "1", "2", `"z"`, "undefined"])).join(", ")}, 4]`],
  [1, () => `[${r.list(r.range(1, 6), () => r.pick(["1.5", "2.25", "-0", "NaN", "3"])).join(", ")}]`],
  [1, () => `new Array(${r.range(0, 12)})`],
  [0.7, () => `[${r.list(r.range(1, 5), () => `"${r.pick(["b", "a", "10", "9", "", "é"])}"`).join(", ")}]`],
  [0.5, () => `Array.from({ length: ${r.pick([3, 40, 300])} }, (_, i) => i * ${r.range(1, 7)} % 13)`],
  [0.3, () => `Object.assign([1, 2], { ${r.pick([3, 5, 100, 5000])}: 7, foo: 1 })`],
  [0.2, () => `(function () { return arguments; })(1, 2, 3)`],
  [0.2, () => `{ 0: "a", 2: "c", length: ${r.range(2, 4)} }`],
])();

export function arrays(r) {
  const out = [], n = r.range(2, 4), a = () => `V[${r.int(n)}]`, huge = r.chance(0.08);
  const odd = ["0.5", "-0", "NaN", `"1"`, `"01"`, `"foo"`, "4294967295", ...(huge ? [4294967294, 2147483648, 2147483647, 1000000] : [1000, 20000])];
  const i = () => r.weighted([[8, () => r.range(0, 8)], [1, () => r.range(-3, -1)], [1, () => r.range(9, 40)], [huge ? 4 : 0.3, () => r.pick(odd)]])();
  const e = () => r.weighted([[6, () => small(r)], [1, () => `"e${r.int(9)}"`], [0.6, () => "undefined"], [0.3, () => "{ k: 1 }"], [0.3, () => `[${r.int(5)}]`]])();
  if (r.chance(0.3)) out.push(`"use strict";`);
  out.push(`const V = [\n  ${r.list(n, () => LITS(r)).join(",\n  ")},\n];`);
  out.push(`function ge(a, i) { return a[i]; }`, `function se(a, i, v) { a[i] = v; return a.length; }`, `function sum(a) { let s = 0; for (let i = 0; i < a.length && i < 400; i++) s += a[i]; return s; }`,
    `function of_(a) { let s = ""; let c = 0; for (const v of a) { s += S(v, 2) + "|"; if (++c > 60) break; } return s; }`, `function in_(a) { let s = ""; for (const k in a) { s += k + "|"; if (s.length > 200) break; } return s; }`);
  out.push(`function look(t) { for (let i = 0; i < V.length; i++) P(t, i, V[i], V[i]?.length); }`, `look("start");`);
  const cb = () => r.pick([`(v, i) => v > ${r.int(5)}`, `(v) => v`, `(v, i, o) => i`, `(v, i) => { log.push(i); return i === ${r.int(6)}; }`, `(v) => typeof v === "number"`, `(v, i, o) => { if (i === ${r.int(4)}) ${r.pick(["o.length = 2", "o.push(99)", "delete o[i + 1]", "o[i + 1] = 'mut'", "o.pop()"])}; return v; }`]);
  const cmp = r.pick(["", "(x, y) => (x | 0) - (y | 0)", "(x, y) => (y | 0) - (x | 0)", "(x, y) => (S(x) > S(y)) - (S(x) < S(y))", "undefined"]);
  const lim = (s) => `if (${s}.length < 3000) `;
  const op = () => {
    const v = a(), w = a();
    if (huge) return r.pick([`P(se(${v}, ${i()}, ${e()}))`, `P(ge(${v}, ${i()}))`, `P(${v}.push(${e()}))`, `P(${v}.pop())`, `P(delete ${v}[${i()}])`, `${v}.length = ${r.pick([0, 3, 4294967295, 2147483648])}`, `P(Object.keys(${v}).join())`]);
    return r.weighted([
      [5, () => `P(se(${v}, ${i()}, ${e()}))`],
      [3, () => `P(ge(${v}, ${i()}), ge(${v}, ${i()}))`],
      [3, () => `P(${lim(v).slice(3, -1)} && ${v}.push(${r.list(r.range(0, 3), e).join(", ")}))`],
      [2, () => `P(${v}.${r.pick(["pop", "shift"])}())`],
      [1.5, () => `P(${lim(v).slice(3, -1)} && ${v}.unshift(${r.list(r.range(0, 3), e).join(", ")}))`],
      [2, () => `P(${lim(v).slice(3, -1)} && ${v}.splice(${r.list(r.range(0, 5), (k) => (k < 2 ? r.range(-3, 5) : e())).join(", ")}))`],
      [2, () => `${v}.length = ${r.weighted([[6, r.range(0, 8)], [1, 50], [0.3, 20000], [0.2, -1], [0.2, `"3"`]])}`],
      [2, () => `P(delete ${v}[${i()}])`],
      [1, () => `Object.defineProperty(${v}, ${r.range(0, 6)}, { ${r.pick([`value: ${e()}, writable: ${r.chance(0.5)}, configurable: true, enumerable: ${r.chance(0.7)}`, `get() { return "g"; }, configurable: true, enumerable: true`, `get() { return this.length; }, set(x) { P("es", x); }, configurable: true`])} })`],
      [0.4, () => `Object.defineProperty(${v}, "length", { writable: false })`],
      [0.4, () => `Object.${r.pick(["freeze", "seal", "preventExtensions"])}(${v})`],
      [0.6, () => r.pick([`Array.prototype[${r.range(0, 4)}] = "proto"`, `delete Array.prototype[${r.range(0, 4)}]`, `Object.prototype[${r.range(0, 4)}] = "oproto"`, `delete Object.prototype[${r.range(0, 4)}]`, `Object.setPrototypeOf(${v}, ${r.pick(["Array.prototype", "{ 1: 'cp' }", "null", "[5, 6, 7]"])})`])],
      [1.5, () => `P(${v}.concat(${r.pick([w, e(), "", `${w}, ${e()}`])}).length)`],
      [1.5, () => `P(${v}.slice(${r.list(r.range(0, 2), () => r.range(-4, 6)).join(", ")}))`],
      [1.5, () => `P(${v}.${r.pick(["indexOf", "includes", "lastIndexOf"])}(${e()}${r.chance(0.3) ? `, ${r.range(-3, 4)}` : ""}))`],
      [1.5, () => `{ const log = []; P(${v}.${r.pick(["map", "filter", "some", "every", "find", "findIndex", "findLast", "findLastIndex", "forEach", "flatMap"])}(${cb()}), log); }`],
      [0.7, () => `P(${v}.${r.pick(["reduce", "reduceRight"])}((x, y, i) => x + "," + S(y, 2)${r.chance(0.6) ? `, "i"` : ""}))`],
      [1, () => `P(${v}.sort(${cmp}))`],
      [0.7, () => `P(${v}.reverse())`],
      [0.6, () => `P(${v}.${r.pick([`toSorted(${cmp})`, "toReversed()", `toSpliced(${r.range(0, 3)}, 1, 8)`, `with(${r.range(-2, 3)}, 8)`])})`],
      [0.6, () => `P(${v}.fill(${e()}, ${r.range(-2, 3)}, ${r.range(0, 6)}))`],
      [0.6, () => `P(${v}.copyWithin(${r.range(-3, 4)}, ${r.range(-3, 4)}${r.chance(0.5) ? `, ${r.range(0, 5)}` : ""}))`],
      [0.6, () => `P(${v}.join("${r.pick([",", "", "--"])}"))`],
      [0.6, () => `P(${v}.flat(${r.range(0, 2)}))`],
      [1, () => `P(sum(${v}))`],
      [1, () => `P(of_(${v}), in_(${v}))`],
      [1, () => `P([...${v}.${r.pick(["keys", "values", "entries"])}()].slice(0, 20))`],
      [1, () => `V[${r.int(n)}] = ${r.pick([LITS(r), `[...${w}]`, `${w}.slice()`, `Array.from(${w})`, `${w}.concat(${v})`])}`],
      [0.7, () => `{ const [p, q = "dq", ...z] = ${v}; P(p, q, z); }`],
      [0.6, () => `P(((...z) => z.length)(...${v}))`],
      [0.5, () => `{ let c = 0; for (const x of ${v}) { P(x); if (++c > 5) break; ${r.pick([`${v}.push(c)`, `${v}.shift()`, `${v}.length = 1`, `${v}[c] = "it"`])}; } }`],
      [0.4, () => `P(Math.max(...${v}), Math.min.apply(null, ${v}))`],
      [0.4, () => `P(${v}[${i()}]++, ${v})`],
      [0.4, () => `P(Object.keys(${v}).slice(0, 20).join(), JSON.stringify(${v})?.slice(0, 200))`],
      [0.4, () => `${v}.${r.pick(["foo", "bar"])} = ${e()}`],
    ])();
  };
  for (let k = r.range(8, 30); k > 0; k--) out.push(`{ const e = T(() => { ${op()}; }); if (e) P(e); }`, ...(r.chance(0.5) ? [`look(${k});`] : []));
  out.push(`look("end");`);
  return out.join("\n");
}

const TA = ["Int8Array", "Uint8Array", "Uint8ClampedArray", "Int16Array", "Uint16Array", "Int32Array", "Uint32Array", "Float32Array", "Float64Array", "BigInt64Array", "BigUint64Array"];

export function buffers(r) {
  const out = [], n = r.range(2, 4), a = () => `V[${r.int(n)}]`;
  const v = () => r.weighted([[8, () => r.pick(PRIMS)], [3, () => `${r.range(-300, 300)}n`], [1, () => "{ valueOf() { return 3.7; } }"]])();
  out.push(`const B = new ArrayBuffer(${r.pick([32, 64])}${r.chance(0.5) ? ", { maxByteLength: 96 }" : ""});`);
  const make = () => `new ${r.pick(TA)}(${r.pick([`${r.range(0, 9)}`, `B`, `B, ${r.pick([0, 8, 16, 3])}`, `B, 8, ${r.range(0, 4)}`, `[1, 2.5, -1, 300]`, `[1n, -1n, 5n]`, `[1, , "7"]`])})`;
  out.push(`const V = [${r.list(n, () => `T(() => ${make()})`).join(", ")}];`);
  out.push(`function ge(a, i) { return a[i]; }`, `function se(a, i, v) { a[i] = v; return a[i]; }`, `function show(a) { return ArrayBuffer.isView(a) ? a.constructor.name + a.length + ":" + Array.from(a).map((v) => S(v)).join() : S(a); }`, `function look() { V.forEach((a) => P(show(a))); }`, `look();`);
  const op = () => {
    const t = a(), i = r.weighted([[8, () => r.range(0, 8)], [1, () => r.pick(["-1", "100", "1.5", `"1"`, `"-0"`, "4294967296"])]])();
    return r.weighted([
      [6, () => `P(se(${t}, ${i}, ${v()}))`],
      [3, () => `P(ge(${t}, ${i}))`],
      [2, () => `P(${t}.fill(${v()}, ${r.range(-2, 4)})?.length)`],
      [2, () => `V[${r.int(n)}] = ${t}.${r.pick(["subarray", "slice"])}(${r.range(-3, 4)}, ${r.range(-1, 6)})`],
      [2, () => `try { ${t}.set(${r.pick([a(), "[1, 2]", "[9n]", `{ length: 1, 0: "5" }`])}, ${r.range(0, 4)}); } catch { P("set threw"); }`],
      [1, () => `V[${r.int(n)}] = ${make()}`],
      [1, () => `V[${r.int(n)}] = new ${r.pick(TA)}(${a()})`],
      [1, () => `P(show(${t}.${r.pick(["sort()", "reverse()", "toSorted()", "toReversed()", "map((x) => x)", "filter((x, i) => i & 1)", "copyWithin(1, 2)", "copyWithin(0, -2, 4)", `with(0, ${v()})`])}))`],
      [1, () => `P(${t}.${r.pick(["join()", "indexOf(1)", "includes(NaN)", "lastIndexOf(0)", "at(-1)", "findLast((x) => x > 1)", "reduce((x, y) => x + y)", "byteLength", "byteOffset"])})`],
      [1, () => `B.resize(${r.range(0, 12) * 8})`],
      [0.2, () => `P(B.transfer(${r.range(0, 40)}).byteLength)`],
      [2, () => { const k = r.pick(["Int8", "Uint8", "Int16", "Uint16", "Int32", "Uint32", "Float32", "Float64", "BigInt64", "BigUint64"]); return `{ const d = new DataView(B, ${r.range(0, 9)}); d.set${k}(${r.range(0, 9)}, ${v()}, ${r.chance(0.5)}); P(d.get${k}(${r.range(0, 9)}, ${r.chance(0.5)})); }`; }],
      [0.5, () => `P(Object.getOwnPropertyDescriptor(${t}, ${i}), ${i} in ${t}, delete ${t}[${i}])`],
      [0.5, () => `P(Object.defineProperty(${t}, ${i}, { value: ${v()}, writable: true, enumerable: true, configurable: true })?.length)`],
      [0.4, () => `${r.pick(["Object.prototype[20] = 5", `${t}.foo = 1; P(Object.keys(${t}).join())`, `Object.setPrototypeOf(${t}, [7, 8])`])}`],
    ])();
  };
  for (let k = r.range(8, 25); k > 0; k--) out.push(`{ const e = T(() => { ${op()}; }); if (e) P(e); }`, ...(r.chance(0.4) ? ["look();"] : []));
  out.push("look();");
  return out.join("\n");
}
