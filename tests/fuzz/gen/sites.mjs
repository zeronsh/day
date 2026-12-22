import { small } from "./common.mjs";

const TYPED = ["Int8Array", "Uint8Array", "Uint8ClampedArray", "Int16Array", "Uint16Array", "Int32Array", "Uint32Array", "Float16Array", "Float32Array", "Float64Array", "BigInt64Array", "BigUint64Array"];
const COMPARE = ["<", "<=", ">", ">=", "==", "!=", "===", "!=="];
const BITS = ["&", "|", "^", "<<", ">>", ">>>"];
const ARITH = ["+", "-", "*", "/", "%", "**"];
const CONSTANTS = ["0", "1", "2", "-1", "7", "31", "32", "255", "32767", "32768", "-32768", "-32769", "65535", "100000", "2147483647", "-2147483648", "2147483648", "4294967295", "0.5", "0.25", "2.5", "-0.5", "1e300", "-0", "0.1", "1 / 0", "0 / 0"];
const PROPERTIES = ["x", "y", "length", "size", "name", "0", "constructor"];

const HOOKS = [
  "A.length = 0", "A.push(7)", "A[2] = 'late'", "delete A[1]", "A.length = 200000", "O.x = 'hooked'", "delete O.x", "O.y = { z: 1 }", "Object.freeze(O)", "Object.freeze(A)",
  "Object.defineProperty(O, 'x', { get() { return 'got'; }, configurable: true })", "Object.defineProperty(A, 0, { get() { return 'got'; }, configurable: true })",
  "Array.prototype[1] = 'proto'", "Object.prototype.y = 'proto'", "Object.setPrototypeOf(O, { x: 'inherited' })", "Object.setPrototypeOf(A, null)", "A[1000] = 1", "G = 'global'", "throw 'hook'", "O = { y: 1, x: 2 }", "A = [1.5, , 3]",
];

const valued = (r, v) => r.pick([`{ valueOf() { return ${v}; } }`, `{ valueOf() { L("v"); return ${v}; } }`, `{ [Symbol.toPrimitive](h) { L(h); return ${v}; } }`, `{ valueOf() { hook(); return ${v}; } }`, `{ toString() { hook(); return "${v}"; }, valueOf: null }`]);

export const KINDS = {
  int: (r) => r.pick(["0", "1", "2", "3", "5", "-1", "-3", "40", "100000", "2147483646", "2147483647", "-2147483648", "-2147483647"]),
  double: (r) => r.pick(["0.5", "1.5", "-2.25", "1e21", "-0", "0 / 0", "1 / 0", "-1 / 0", "2147483648", "4294967295", "4294967296", "9007199254740991", "5e-324", "1.7976931348623157e308", "3.0000000000000004"]),
  whole: (r) => r.pick(["1.5 + 1.5", "0.5 * 2", "7 / 7", "-0", "2 ** 31", "1e3 / 10"]),
  string: (r) => r.pick([`""`, `"a"`, `"abc"`, `"12"`, `" 7 "`, `"0x10"`, `"1e3"`, `"\\u{1f600}z"`, `"é"`, `"length"`, `"x"`, `"0"`, `"abcdefghijklmnopqrstuvwxyz".slice(3)`, `"q".repeat(40) + 1`]),
  big: (r) => r.pick(["0n", "1n", "-1n", "3n", "2n ** 63n", "-(2n ** 64n)", "12345678901234567890n"]),
  odd: (r) => r.pick(["null", "undefined", "true", "false", "Symbol.iterator", "Symbol('q')"]),
  array: (r) => r.pick(["[1, 2, 3]", "[1.5, 2.5]", "[]", "[1, , 3]", "['a', 'b']", "[[1], { x: 2 }]", "[1, 'b', 2.5, null]", "A", "new Array(5)", "Array.from({ length: 40 }, (_, i) => i)", "Object.assign([1, 2], { x: 9 })", "Object.freeze([4, 5])"]),
  object: (r) => r.pick(["{ x: 1, y: 2 }", "{ y: 1, x: 2 }", "{ x: 1.5 }", "O", "{}", "{ x: 'sx', length: 2, 0: 'e0' }", "{ get x() { return 'gx'; }, set x(v) { L('sx'); } }", "Object.create({ x: 'px', y: 'py' })", "Object.freeze({ x: 1, y: 2 })", "Object.create(null)", "new Ka(3)", "new Kb(4)", "{ m(q) { return q; }, x: 5 }", "{ __proto__: [7, 8, 9] }", "{ a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, x: 8, y: 9 }"]),
  typed: (r) => { const t = r.pick(TYPED); return t.startsWith("Big") ? `new ${t}([1n, -2n, 3n])` : `new ${t}([1, -2, 300, 0.5, 70000])`; },
  valued: (r) => valued(r, r.pick(["1", "2.5", "3", `'s'`, "4n", "null"])),
  callable: (r) => r.pick(["(q) => q", "function (q) { return [this === undefined, q, arguments.length]; }", "Ka", "Kb", "Math.max", "Ka.prototype.m", "((p, q) => q).bind(null, 1)", "new Proxy(Ka, {})", "function* (q) { yield q; }", "async () => {}", "class { constructor(q) { this.q = q; } }", "(q, z = 3) => z", "(...q) => q.length", "String", "Array", "Object", "Function.prototype"]),
  proxy: (r) => r.pick(["new Proxy([1, 2, 3], {})", "new Proxy({ x: 1 }, { get(t, k) { L('get ' + String(k)); return t[k]; } })", "new Proxy({ x: 1 }, { set() { return false; }, has() { return true; } })", "new Proxy({}, { deleteProperty() { return false; }, get() { hook(); return 1; } })"]),
  collection: (r) => r.pick(["new Map([[1, 2], ['a', 'b'], [0.5, 1]])", "new Map([[1n, 1]])", "new Set([1, 'a', 2.5])", "new Set()", "new WeakMap()", "new WeakSet()", "new Map(Array.from({ length: 30 }, (_, i) => [i, i]))"]),
  exotic: (r) => r.pick(["(function () { return arguments; })(1, 2, 3)", "(function (p, q) { q = 9; return arguments; })(1, 2)", "new String('str')", "new Number(5)", "Object(1n)", "Object(Symbol.iterator)", "new Boolean(false)", "/a/g", "new Date(NaN)", "globalThis", "[1, 2][Symbol.iterator]()", "new Error('e')", "(function* () { yield 1; yield 2; })()"]),
};
export const FAMILIES = Object.keys(KINDS);
const SCENARIOS = [["int"], ["double"], ["int", "double"], ["int", "whole"], ["string"], ["string", "int"], ["array"], ["object"], ["typed"], ["big"], ["callable"], ["collection"], ["array", "int"], ["object", "string"], ["typed", "int"], ["exotic"], ["int", "odd"]];

class Kernel {
  constructor(r) { this.r = r; this.generator = r.chance(0.12); this.wraps = r.chance(0.12); this.depth = 0; }

  name() { return this.r.pick(["a", "a", "b", "b", "c", "s"]); }
  constant() { return this.r.pick(CONSTANTS); }

  leaf() {
    const r = this.r;
    return r.weighted([[8, () => this.name()], [2, () => this.constant().replace(/.* .*/, "($&)")], [0.3, () => small(r)], [0.4, () => "G"], [0.3, () => "U"], [this.generator ? 1.5 : 0, () => `(yield ${this.name()})`], [0.2, () => "this"]])();
  }

  value(d = 2) {
    const r = this.r, v = () => this.value(d - 1), n = () => this.name();
    if (d <= 0) return this.leaf();
    return r.weighted([
      [3, () => this.leaf()],
      [5, () => `(${v()} ${r.pick(ARITH)} ${v()})`.replace(/\((-[^ ]*|[-+~!]\(.*) \*\*/, "(($1) **")],
      [2, () => `(${n()} ${r.pick(ARITH.slice(0, 5))} ${this.constant().replace(/.* .*/, "($&)")})`],
      [1.2, () => `(${this.constant().replace(/.* .*/, "($&)")} ${r.pick(ARITH.slice(0, 5))} ${n()})`],
      [2, () => `(${n()} * ${n()} ${r.pick(["+", "-", "+"])} ${n()})`],
      [1, () => `(${n()} + ${n()} * ${n()})`],
      [2, () => `(${v()} ${r.pick(BITS)} ${r.chance(0.6) ? r.pick(["0", "1", "5", "31", "33", "-1", "65535", "0.5", "4294967295", "2147483648"]) : v()})`],
      [1.5, () => `(${r.pick(["-", "+", "~", "!", "typeof ", "void "])}(${v()}))`],
      [1.5, () => r.pick(["++", "--"]).replace(/.*/, (op) => (r.chance(0.5) ? `(${op}${n()})` : `(${n()}${op})`))],
      [2.5, () => `${n()}[${r.chance(0.4) ? r.pick(["0", "1", "2", "9", `"x"`, `"0"`]) : v()}]`],
      [2.5, () => `${n()}.${r.pick(["x", "y", "length", "length", "size", "name", "z"])}`],
      [0.5, () => `${n()}?.${r.pick(["x", "y", "x.z", "m?.(1)", "[0]", "x?.y"])}`],
      [1.2, () => this.call(d)],
      [1.2, () => this.intrinsic(d)],
      [1.2, () => this.alias(d)],
      [1, () => `(${this.test(d - 1)} ? ${v()} : ${v()})`],
      [0.7, () => `(${v()} ${r.pick(["&&", "||", "??"])} ${v()})`.replace(/\((.*)\)/s, (m) => m)],
      [0.6, () => `[${v()}, ${v()}]`],
      [0.4, () => `{ x: ${v()}, y: ${v()} }`.replace(/.*/s, "($&)")],
      [0.5, () => `\`\${${v()}}|\${${n()}}\``],
      [0.4, () => `(${n()} + "" + ${v()} + ${n()})`],
      [0.4, () => this.test(d - 1)],
      [0.3, () => `(delete ${n()}${r.pick([".x", "[0]", `[${n()}]`, ".length"])})`],
      [0.3, () => `[...${n()}]`],
    ])();
  }

  call(d) {
    const r = this.r, n = () => this.name(), v = () => this.value(d - 1);
    return r.pick([
      () => `${n()}(${v()})`, () => `${n()}(${n()}, ${v()})`, () => `${n()}.call(${n()}, ${v()})`, () => `${n()}.apply(${n()}, ${n()})`, () => `${n()}(...${n()})`, () => `${n()}.m(${v()})`, () => `new ${n()}(${v()})`, () => `new ${n()}(...${n()})`,
      () => `F1(${v()})`, () => `F2(${v()}, ${v()})`, () => `F2(${n()})`, () => `F3(${v()}, ${n()}, ${v()}, 1)`, () => `${n()}.x(${v()})`, () => `F2.call(${n()}, ${v()})`, () => `F2.apply(${n()}, ${n()})`, () => `F1.bind(${n()})(${v()})`,
    ])();
  }

  intrinsic(d) {
    const r = this.r, n = () => this.name(), v = () => this.value(d - 1);
    return r.pick([
      () => `Math.${r.pick(["floor", "ceil", "trunc", "round", "abs", "sqrt", "sign"])}(${r.chance(0.9) ? v() : ""})`,
      () => `Math.${r.pick(["max", "min"])}(${r.list(r.range(0, 3), v).join(", ")})`,
      () => `${n()}.${r.pick(["charCodeAt", "codePointAt", "charAt"])}(${r.chance(0.9) ? v() : ""})`,
      () => `String.fromCharCode(${r.list(r.range(0, 2), v).join(", ")})`,
      () => `Array.isArray(${r.chance(0.9) ? v() : ""})`,
      () => `${n()}.${r.pick(["get", "has", "delete", "add"])}(${r.chance(0.92) ? v() : ""})`,
      () => `${n()}.set(${r.list(r.range(0, 2), v).join(", ")})`,
      () => `${n()}.push(${r.list(r.range(0, 2), v).join(", ")})`,
      () => `${n()}.${r.pick(["pop", "shift"])}()`,
      () => `${n()}.${r.pick(["indexOf", "includes", "at"])}(${v()})`,
      () => `${n()}.${r.pick(["map", "filter", "forEach"])}(${r.pick(["F1", "F2", n()])})`,
      () => `Object.is(${n()}, ${v()})`,
    ])();
  }

  alias(d) {
    const r = this.r, x = r.pick(["a", "b", "s"]), y = this.name(), v = () => this.value(d - 1);
    return r.pick([
      () => `(${x} + (${x} = ${v()}))`, () => `(${x} ${r.pick(ARITH.slice(0, 5))} (${x} = ${v()}) ${r.pick(["+", "-"])} ${x})`, () => `[${x}, ${x} = ${v()}, ${x}]`, () => `(${x} += (${x} = ${y}, ${v()}))`, () => `(${x} * ${x}++ + ${x})`, () => `(${x}++ + ${x}++)`,
      () => `F2(${x}, ${x} = ${v()})`, () => `F3(${x}, ${x}++, ${x})`, () => `${x}[${x} = ${y}]`, () => `(${x}[${y}] = ${x} = ${v()})`, () => `(${x}.x = ${x} = ${v()})`, () => `(${x} < (${x} = ${v()}))`, () => `(${x} - --${x})`,
      () => `([${x}, s] = [s, ${x}], ${x})`, () => `([${x}.x, ${x}.y] = [${x}.y, ${x}.x], ${x})`, () => `([${y}[0], ${y}[1]] = [${y}[1], ${y}[0]], ${y})`, () => `({ x: ${x}, y: s = ${x} } = ${y}, ${x})`, () => `([${x} = ${v()}, ...s] = ${y}, ${x})`, () => `(${x} ${r.pick(["&&", "||", "??"])}= ${v()})`,
      () => `(${x} ${r.pick([...ARITH, ...BITS])}= ${v()})`, () => `(${x}[0] ${r.pick(["", ...ARITH, ...BITS])}= ${v()})`, () => `(${x}.x ${r.pick(["", ...ARITH, "&&", "??"])}= ${v()})`, () => `(${x}[${y}] ${r.pick(["", "+", "-", "|"])}= ${v()})`, () => `${x}.x${r.pick(["++", "--"])}`, () => `${x}[${r.pick(["0", y])}]${r.pick(["++", "--"])}`, () => `(G ${r.pick(["", "+", "-"])}= ${v()})`, () => `(U ${r.pick(["", "+", "-"])}= ${v()})`,
    ])();
  }

  test(d = 1) {
    const r = this.r, n = () => this.name(), v = () => this.value(d - 1);
    return r.weighted([
      [5, () => `(${n()} ${r.pick(COMPARE)} ${n()})`],
      [5, () => `(${n()} ${r.pick(COMPARE)} ${this.constant().replace(/.* .*/, "($&)")})`],
      [1, () => `(${this.constant().replace(/.* .*/, "($&)")} ${r.pick(COMPARE)} ${n()})`],
      [2, () => `(${v()} ${r.pick(COMPARE)} ${v()})`],
      [2, () => `!${this.test(d)}`],
      [2, () => `(typeof ${n()} ${r.pick(["===", "!==", "==", "!="])} ${r.pick([`"number"`, `"string"`, `"object"`, `"function"`, `"undefined"`, `"boolean"`, `"bigint"`, `"symbol"`, `"other"`])})`],
      [1, () => `(${n()} ${r.pick(["===", "!==", "==", "!="])} ${r.pick(["null", "undefined", "true", `"a"`, `""`])})`],
      [1.5, () => `(${this.test(0)} ${r.pick(["&&", "||"])} ${this.test(0)})`],
      [1, () => n()],
      [0.7, () => `(${r.pick([n(), `"x"`, "0", "1"])} in ${n()})`],
      [0.7, () => `(${n()} instanceof ${r.pick([n(), "Ka", "Kb", "Array", "Object"])})`],
      [0.3, () => `(${n()}?.x != null)`],
    ])();
  }

  loop() {
    const r = this.r, i = "i" + this.depth, big = r.chance(0.12), start = big ? "39990" : r.pick(["0", "0", "0", "-2", "1", "0.5", "b"]), limit = r.weighted([[4, "a.length"], [2, "b.length"], [2, "b"], [1, "a"], [2, String(r.range(2, 12))], [0.5, "6.5"], [0.4, "c"], [0.3, "'5'"]]);
    const bound = big ? "40000" : limit, step = r.weighted([[8, `${i}++`], [1, `++${i}`], [1, `${i} += 1`], [0.5, `${i} += 0.5`], [0.5, `${i} += 2`]]), cmp = r.weighted([[6, "<"], [2, "<="], [0.5, "!="], [0.5, "!=="]]);
    this.depth++;
    const body = r.list(r.range(1, 2), () => this.element(i));
    this.depth--;
    return r.pick([
      () => `for (let ${i} = ${start}; ${i} ${cmp} ${bound}; ${step}) { if (n++ > 60) break; ${body.join(" ")} }`,
      () => `for (let ${i} = ${start}, e = ${bound}; ${i} ${cmp} e; ${step}) { if (n++ > 60) break; ${body.join(" ")} }`,
      () => `{ let ${i} = ${start}; do { if (n++ > 60) break; ${body.join(" ")} } while (++${i} ${cmp} ${bound}); }`,
      () => `{ let ${i} = ${start}; while (${i}++ ${cmp} ${bound}) { if (n++ > 60) break; ${body.join(" ")} } }`,
      () => `for (let ${i} = ${r.pick(["5", "a.length - 1", "a.length"])}; ${i}${r.pick(["-- > 0", " >= 0", " > -1"])}; ${i}--) { if (n++ > 60) break; ${body.join(" ")} }`,
    ])();
  }

  element(i) {
    const r = this.r;
    return r.weighted([
      [4, () => `s ${r.pick(["+", "+", "-", "*", "|", "^"])}= a[${i}];`],
      [2, () => `s = s ${r.pick(ARITH.slice(0, 4))} ${i};`],
      [2, () => `a[${i}] = ${r.pick([i, "s", "c", `${i} * 0.5`, `a[${i} + 1]`, `a[${i}] + 1`])};`],
      [1, () => `a[${i}]${r.pick(["++", "--"])};`],
      [1, () => `s = a[${i}] * b + s;`],
      [1, () => `s += a[${i}]${r.pick([".x", ".length", "[0]"])};`],
      [1, () => `if (a[${i}] ${r.pick(COMPARE)} ${r.pick(["b", "s", "0", "2.5"])}) s = ${r.pick([i, `a[${i}]`])};`],
      [1, () => `s += a.charCodeAt(${i});`],
      [1, () => `if (${i} === ${r.range(1, 4)}) { ${r.pick(["a = b;", "hook();", "b = a;", "c = s;", "a.length = 1;", "s = c;", "a = 'xyz';"])} }`],
      [1, () => `s = ${this.value(1)};`],
      [0.6, () => `(R.push(() => ${i}));`],
    ])();
  }

  statement(d = 1) {
    const r = this.r;
    return r.weighted([
      [5, () => `s = ${this.value(2)};`],
      [3, () => `L(${this.value(2)});`],
      [2, () => `${r.pick(["a", "b", "c"])} = ${this.value(1)};`],
      [4, () => this.loop()],
      [3, () => `if (${this.test()}) { ${this.statement(d - 1)} }${r.chance(0.5) ? ` else { ${this.statement(d - 1)} }` : ""}`],
      [d > 0 ? 1.5 : 0, () => `try { ${this.statement(d - 1)} ${r.chance(0.3) ? `throw ${this.name()};` : ""} } ${r.pick([`catch (e) { L(E(e), s); }`, `finally { L("f", ${this.name()}); ${r.chance(0.2) ? "s = 'fin';" : ""} }`, `catch { s = b; } finally { ${this.statement(0)} }`])}`],
      [0.7, () => `switch (${this.name()}) { case 0: s = "zero"; break; case 1: s = "one"; case 2: L("two"); break; case ${r.pick(["b", `"a"`, "1.5", "null"])}: L("odd"); break; default: L("default"); }`],
      [0.7, () => `switch (${this.name()}) { case 0: L(0); case 1: L(1); break; case 2: L(2); break; case 3: L(3); break; case 4: case 5: L(5); break; ${r.chance(0.5) ? "default: L('d');" : ""} }`],
      [0.8, () => `for (const v of ${this.name()}) { if (n++ > 40) break; ${r.pick(["s += v;", "L(v);", "if (n === 2) hook();", "a = v;"])} }`],
      [0.6, () => `for (const k in ${this.name()}) { if (n++ > 40) break; ${r.pick(["L(k);", "s += k;", "if (n === 2) hook();"])} }`],
      [0.7, () => r.pick([`{ const [p, q = s] = ${this.name()}; L(p, q); }`, `{ const { x, y = 1, ...z } = ${this.name()}; L(x, y); s = z; }`, `{ const { length, [${r.pick([`"x"`, "b", "0"])}]: q } = ${this.name()}; L(length, q); }`, `{ const [p, ...q] = ${this.name()}; L(p); s = q.length; }`])],
      [0.4, () => "hook();"],
      [this.generator ? 1.5 : 0, () => `L(yield ${this.name()});`],
      [0.4, () => `R.push(() => ${r.pick(["a", "b++", "s", "(a = b)"])});`],
      [0.3, () => `for (const f of R.splice(0)) L(f());`],
    ])();
  }

  source(name) {
    const r = this.r;
    const strict = r.chance(0.2) ? `"use strict"; ` : "", scope = !strict && r.chance(0.08) ? "eval(''); " : "";
    let body = r.list(r.range(1, 4), () => this.statement()).join("\n  ");
    if (this.wraps) body = `try {\n  ${body}\n  } finally { L("end", typeof s); }`;
    const inner = `${strict}${scope}let s = ${r.pick(["0", "0", "0", "1", "0.5", "''", "a", "b", "c", "undefined"])}, n = 0; const R = [];\n  ${body}\n  return ${r.pick(["s", "s", "[s, a, b, c]", "[a, s]", "a"])};`;
    return this.generator ? `function* ${name}(a, b, c) {\n  ${inner}\n}` : `function ${name}(a, b, c) {\n  ${inner}\n}`;
  }
}

export function sites(r) {
  const out = [
    `var LOG = [], G = 1, U = 0, A, O, hook = () => {};`,
    `function L(...v) { if (LOG.length < 60) LOG.push(v.map((x) => S(x, 1)).join(" ")); return v[0]; }`,
    `delete Object.getPrototypeOf(Int8Array.prototype).set;`,
    `function F1(p) { return p; }`,
    `function F2(p, q) { return ${r.pick(["p + q", "q", "[p, q]", "p * q", "p < q"])}; }`,
    `function F3(p, q, z) { ${r.pick(["", "'use strict';", "p = z;"])} return ${r.pick(["arguments.length", "arguments[0]", "z", "this"])}; }`,
    `class Ka { constructor(q) { this.x = q; this.y = 1; } m(q) { return this.x; } }`,
    `class Kb extends Ka { constructor(...q) { super(...q); this.z = 2; } m(q) { return super.m(q) + q; } }`,
    `function reset() { A = [1, 2, 3]; O = { x: 1, y: 2 }; G = 1; U = 0; LOG = []; delete Array.prototype[1]; delete Object.prototype.y; }`,
    `function run(t, f) { reset(); var v = T(f); if (v && typeof v.next === "function" && typeof v.return === "function" && !Array.isArray(v) && !(v instanceof Error)) { var g = v; v = []; for (var i = 0; i < 6; i++) { var e = T(() => (i === ${r.range(3, 9)} ? g.${r.pick(["throw", "return"])}(i) : g.next(${r.pick(["i", "'n'", "i / 2"])}))); v.push(S(e)); if (typeof e === "string" || e?.done) break; } v = v.join(); } var s = S(v); if (s.length > 400) s = s.slice(0, 400) + s.length; delete Array.prototype[1]; delete Object.prototype.y; P(t, s, LOG.join("; ").slice(0, 600)); }`,
  ];
  const kernels = r.list(r.range(1, 3), (i) => {
    const k = new Kernel(r);
    out.push(k.source("k" + i));
    return "k" + i;
  });
  const tuple = (kinds) => r.list(3, () => KINDS[r.pick(kinds)](r)).join(", ").replace(/(^|, )\{/g, "$1{");
  for (let round = r.range(2, 5); round > 0; round--) {
    out.push(`hook = () => { ${r.some(HOOKS, 0.08).slice(0, 2).join("; ") || r.pick(HOOKS)}; };`);
    for (const k of kernels) {
      const kinds = r.pick(SCENARIOS), warm = tuple(kinds);
      const leader = r.chance(0.6) ? `for (var w = 0; w < ${r.pick([2, 3, 8, 40])}; w++) { reset(); T(() => { var v = ${k}(${warm}); if (typeof v?.next === "function") for (var j = 0; j < 4; j++) v.next(j); }); }` : `run("${k} warm", () => ${k}(${warm}));`;
      out.push(leader);
      for (let i = r.range(2, 5); i > 0; i--) {
        const some = r.weighted([[3, kinds], [2, [...kinds, r.pick(FAMILIES)]], [2, r.some(FAMILIES, 0.3).concat("int")]]);
        out.push(`run("${k}", () => ${r.chance(0.92) ? `${k}(${tuple(some)})` : `${k}.call(${KINDS[r.pick(FAMILIES)](r)}, ${tuple(some)})`});`);
      }
    }
  }
  return out.join("\n");
}
