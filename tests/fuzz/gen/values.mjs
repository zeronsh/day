import { NUMS, PRIMS, VALUES, small } from "./common.mjs";

const BIN = ["+", "-", "*", "/", "%", "&", "|", "^", "<<", ">>", ">>>"];
const CMP = ["<", "<=", ">", ">=", "==", "!=", "===", "!=="];
const IMM = [...NUMS, "'5'", "'abc'", "true", "null", "undefined", "10n", "-32767", "127", "128", "-128", "-129"].map((x) => x.replace(/^-/, " -"));

export function arith(r) {
  const out = [], all = r.chance(0.7) ? VALUES : NUMS;
  const vals = r.shuffle(all).slice(0, r.range(8, 16));
  if (r.chance(0.3)) out.push(`"use strict";`);
  out.push(`const X = [${vals.join(", ")}];`);
  out.push(`function row(n, f) { const s = []; for (let i = 0; i < X.length; i++) for (let j = 0; j < X.length; j++) s.push(S(T(() => f(X[i], X[j])))); P(n, s.join(" ")); }`);
  const k = () => r.pick(IMM);
  const form = () => {
    const o = r.pick(BIN), c = r.pick(CMP);
    return r.weighted([
      [4, () => `return a ${o} b;`],
      [3, () => `return a ${o} ${k()};`],
      [2, () => `return ${k().trim().replace(/^-.*/, "($&)")} ${o} a;`],
      [2, () => `return a ${c} b;`],
      [2, () => `return a ${c} ${k()};`],
      [2, () => `if (a ${c} b) return "t"; return "f";`],
      [2, () => `if (a ${c} ${k()}) return "t"; return "f";`],
      [2, () => `if (!(a ${c} b)) return "t"; return "f";`],
      [1.5, () => `if (!(a ${c} ${k()})) return "t"; else return "f";`],
      [1, () => `return a ${c} b && b ${r.pick(CMP)} ${k()} ? 1 : 2;`],
      [1, () => `let n = 0; while (a ${c} b) { if (++n > 3) break; a${r.pick(["++", "--"])}; } return n;`],
      [1, () => `let n = 0; do { if (++n > 3) break; b${r.pick(["++", "--", " += 1.5"])}; } while (a ${c} b); return [n, b];`],
      [1, () => `return [a${r.pick(["++", "--"])}, a, ${r.pick(["++", "--"])}b, b];`],
      [1, () => `return ${r.pick(["-", "+", "~", "!", "typeof ", "void "])}a;`],
      [1.5, () => `a ${o}= b; b ${r.pick(BIN)}= a; return [a, b];`],
      [1.5, () => `return (a ${o} b) ${r.pick(BIN)} (b ${r.pick(BIN)} a);`],
      [1, () => `return a ${o} b ${o} a;`],
      [0.7, () => `return [a && b, a || b, a ?? b];`],
      [0.7, () => `return a + (a = b) + a;`],
      [0.6, () => `return \`\${a}|\${b}\`;`],
      [0.6, () => `return Math.${r.pick(["max", "min", "imul"])}(a, b);`],
      [0.6, () => `return Math.${r.pick(["floor", "ceil", "round", "trunc", "abs", "sign", "fround", "clz32", "sqrt"])}(a);`],
      [0.5, () => `return [Object.is(a, b), Number(a), String(b)];`],
      [0.4, () => `return a ** ${r.pick(["0", "1", "2", "3", "2n"])};`],
      [0.4, () => `return [parseInt(a), parseFloat(b), Number.isInteger(a), isNaN(b)];`],
      [0.4, () => `switch (a) { case b: return "same"; case 1: return "one"; case "5": return "s5"; case 2147483648: return "big"; default: return "none"; }`],
      [0.4, () => `switch (a) { ${r.list(r.range(3, 9), (i) => `case ${i + r.range(-1, 1)}: ${r.chance(0.7) ? `return ${i};` : "b = 1;"}`).join(" ")} default: return b; }`],
    ])();
  };
  for (let i = r.range(4, 10); i > 0; i--) { const f = form(); out.push(`row(${JSON.stringify(f)}, function (a, b) { ${f} });`); }
  for (let i = r.range(1, 4); i > 0; i--) {
    const [x, y] = [r.pick(NUMS), r.pick(NUMS)], ops = r.list(r.range(1, 4), () => r.pick([`x = x ${r.pick(BIN)} ${k()}`, `x ${r.pick(BIN)}= y`, `y = (y ${r.pick(BIN)} x) | 0`, `x++`, `y--`, `x = y ${r.pick(BIN)} x`, `y = x * y`, `x = -x`, `y += i`]));
    out.push(`{ let x = ${x}, y = ${y}; for (let i = ${r.pick(["0", "-3", "2147483640", "2147483646", "-2147483648"])}, n = 0; n < ${r.range(3, 20)}; i${r.pick(["++", "++", "--", " += 3"])}, n++) { ${ops.join("; ")}; P(i, x, y); } }`);
  }
  return out.join("\n");
}

export function numbers(r) {
  const lit = () => r.weighted([
    [2, () => `${r.range(1, 9)}${r.chance(0.8) ? "." + r.list(r.range(1, 19), () => r.int(10)).join("") : ""}e${r.range(-325, 309)}`],
    [2, () => `${r.u32()}.${r.u32()}`],
    [1, () => `${BigInt(r.u32()) * BigInt(r.u32())}`],
    [1, () => `${r.pick(["9007199254740993", "4.35", "0.000001", "1e-7", "123456789012345680000", "1e21", "1.7976931348623157e308", "2.2250738585072014e-308", "4.9e-324", "0.1", "1.005", "8.345", "25", "0.5", "1.5", "2.5"])}`],
    [1, () => `(${r.u32()} * 2 ** ${r.range(-1100, 960)})`],
    [1, () => r.pick(NUMS)],
  ])();
  const text = () => r.pick([
    () => lit(), () => ` ${lit()} `, () => lit().replace("e", "E+"), () => `${lit()}x`, () => `.${r.u32()}`, () => `${r.int(99)}.`, () => `0x${r.u32().toString(16)}`, () => `0b${r.int(99).toString(2)}`, () => `0o${r.int(99).toString(8)}`,
    () => r.list(r.range(18, 60), () => r.int(10)).join(""), () => `0.${"0".repeat(r.int(30))}${r.u32()}`, () => `+${r.int(9)}`, () => "1_0", () => "\\u00a07\\ufeff", () => "-", () => "e5", () => "Infinityx", () => "-.5e1", () => `${r.int(9)}e`, () => `${r.int(9)}e+`,
  ])().replace(/[()*]/g, "");
  const out = [];
  for (let i = r.range(15, 40); i > 0; i--) {
    const x = lit();
    out.push(`P(T(() => ${r.weighted([
      [5, () => `${x}`], [2, () => `[-(${x}), "" + ${x} + ""]`],
      [2, () => `(${x}).toFixed(${r.range(0, 24)})`], [2, () => `(${x}).toPrecision(${r.range(1, 24)})`], [2, () => `(${x}).toExponential(${r.pick(["", r.range(0, 24)])})`],
      [1, () => `(${r.range(-99999, 99999999)}).toString(${r.range(2, 36)})`], [0.7, () => `(${r.u32()} / ${2 ** r.range(1, 12)}).toString(${r.pick([2, 4, 8, 16, 32])})`],
      [3, () => `Number("${text()}")`], [2, () => `parseFloat("${text()}")`], [2, () => `parseInt("${text()}"${r.chance(0.5) ? `, ${r.pick([2, 8, 10, 16, 36, 0, 1, 37])}` : ""})`],
      [2, () => { const [a, b] = [r.u32(), r.u32()].map((v) => `${r.pick(["", "-"])}${BigInt(v) ** BigInt(r.range(1, 7))}n`); return `(${a}) ${r.pick(["+", "-", "*", "/", "%", "&", "|", "^", "<", "=="])} (${b})`; }],
      [1, () => `[(${r.u32()}n ** ${r.range(0, 9)}n) ${r.pick([">>", "<<"])} ${r.range(0, 200)}n, BigInt.asIntN(${r.range(0, 70)}, (-${r.u32()}n) ** 3n), BigInt.asUintN(${r.range(0, 70)}, -${r.u32()}n)]`],
      [1, () => `BigInt("${r.pick([`${r.u32()}`, `0x${r.u32().toString(16)}`, " 12 ", "", "1.5", "-0x1", "99999999999999999999999999"])}")`],
      [0.7, () => `(${r.u32()}n ** ${r.range(1, 9)}n).toString(${r.range(2, 36)})`], [0.7, () => `[BigInt(${r.pick(["1e20", "2 ** 80", "-0", "1.5", "9007199254740993"])}), Number(${r.u32()}n ** ${r.range(1, 40)}n)]`],
      [0.7, () => `[${r.u32()}n ** 2n < ${x}, ${r.int(9)}n == ${r.int(9)}, Math.fround(${x}), (${x}) % (${lit()})]`],
      [0.7, () => `[(${x}) | 0, (${x}) >>> 0, ~(${x}), Math.imul(${x}, ${r.u32()}), Math.hypot(3, 4), Math.round(${x})]`],
    ])()}));`);
  }
  return out.join("\n");
}

const CH = ["a", "b", "A", "z", "0", "9", " ", "_", "-", ",", "é", "ß", "İ", "\\n", "\\u2028", "\\ud83d\\ude00", "\\ud83d", "\\ude00", "漢", "ÿ", "\\u0100", "$", "\\u0345", "Σ", "\\u0301"];
const SHOW = `function U(s) { if (Array.isArray(s)) return "[" + s.map(U).join() + "]"; if (typeof s !== "string") return S(s); let o = ""; for (let i = 0; i < s.length && i < 200; i++) { const c = s.charCodeAt(i); o += c > 31 && c < 127 ? s[i] : "<" + c.toString(16) + ">"; } return o + "#" + s.length; }\n`;

export function strings(r) {
  const chars = r.chance(0.4) ? CH.slice(0, 10) : CH;
  const lit = (n = 8) => `"${r.list(r.range(0, n), () => r.pick(chars)).join("")}"`;
  const n = r.range(3, 5), s = () => `V[${r.int(n)}]`, i = () => r.range(-3, 12);
  const out = [SHOW + `const V = [${r.list(n, () => r.weighted([[4, () => lit()], [1, () => `${lit(4)}.repeat(${r.range(1, 30)})`], [1, () => `${lit(30)}`]])()).join(", ")}];`];
  const ex = () => r.weighted([
    [4, () => `${s()} + ${s()}`], [1.5, () => `${s()} + ${small(r)}`], [1, () => `${lit()} + ${s()} + ${lit()}`],
    [3, () => `${s()}.${r.pick(["slice", "substring"])}(${i()}, ${i()})`], [1, () => `${s()}.slice(${i()})`],
    [1, () => `${s()}.${r.pick(["toUpperCase", "toLowerCase", "trim", "trimStart", "trimEnd", "toWellFormed", "normalize"])}()`],
    [1, () => `${s()}.normalize("${r.pick(["NFC", "NFD", "NFKC", "NFKD"])}")`],
    [1, () => `${s()}.${r.pick(["padStart", "padEnd"])}(${r.range(0, 30)}${r.chance(0.5) ? `, ${lit(3)}` : ""})`],
    [1.5, () => `${s()}.${r.pick(["replace", "replaceAll"])}(${lit(2)}, ${r.pick([lit(), `"[$&]"`, "\"$$$`$'\"", `(m, p) => m + p`, `"$1$0"`])})`],
    [0.7, () => `${s()}.repeat(${r.range(0, 4)})`], [0.7, () => `${s()}.concat(${s()}, ${r.pick(["1", "null", lit()])})`],
    [0.7, () => `[...${s()}].reverse().join("")`], [0.7, () => `${s()}.split(${lit(1)}).join(${lit(2)})`], [0.5, () => `encodeURIComponent(${s()})`], [0.5, () => `decodeURIComponent(encodeURI(${s()}))`], [0.4, () => `escape(${s()})`],
    [0.5, () => `String.fromCodePoint(${r.pick([65, 233, 55357, 128512, 65535])}, 66)`], [0.5, () => `JSON.stringify(${s()})`],
  ])();
  const q = () => r.weighted([
    [2, () => `[${s()} < ${s()}, ${s()} === ${s()}, ${s()} == ${s()}, ${s()}.localeCompare === undefined]`],
    [2, () => `[${s()}.charCodeAt(${i()}), ${s()}.codePointAt(${i()}), ${s()}[${i()}], ${s()}.at(${i()}), ${s()}.charAt(${i()})]`],
    [2, () => `[${s()}.indexOf(${lit(2)}, ${i()}), ${s()}.lastIndexOf(${lit(2)}), ${s()}.includes(${lit(1)}), ${s()}.startsWith(${lit(1)}, ${r.range(0, 3)}), ${s()}.endsWith(${lit(1)})]`],
    [1.5, () => `${s()}.split(${r.pick([lit(1), `""`, lit(2)])}${r.chance(0.3) ? `, ${r.range(0, 4)}` : ""})`],
    [1, () => `[...${s()}].length`], [1, () => `{ const o = {}; o[${s()}] = 1; o[${s()}] = 2; return Object.keys(o); }`], [0.7, () => `[${s()}.isWellFormed(), ${s()} | 0, +${s()}]`],
    [0.7, () => `{ const m = new Map([[${s()}, 1]]); return [m.get(${s()}), m.has(${s()} + "")]; }`],
  ])();
  for (let k = r.range(10, 35); k > 0; k--) {
    out.push(r.chance(0.55) ? `T(() => { const s = ${ex()}; if (s.length < 5000) V[${r.int(n)}] = s; });` : ((x) => `P(U(T(() => ${x.startsWith("{") ? x : `(${x})`})));`)(q()));
    if (r.chance(0.3)) out.push(`P(V.map(U).join(" "));`);
  }
  out.push(`{ let s = ""; for (let i = 0; i < ${r.range(5, 300)}; i++) { s ${r.pick([`+= ${lit(2)}`, `= ${lit(2)} + s`, `+= i`])}; if (i % ${r.range(7, 50)} === 3) P(s.charCodeAt(i), s.length); } P(U(s)); }`);
  out.push(`P(V.map(U).join(" "));`);
  return out.join("\n");
}

export function regexp(r) {
  const flags = r.some(["i", "g", "m", "s", "y", "d"], 0.25).join("") + r.pick(["", "", "u", "v"]);
  const uni = /[uv]/.test(flags);
  let groups = 0;
  const named = [];
  const atom = (d) => r.weighted([
    [8, () => r.pick(["a", "b", "c", "A", "1", " ", "é"])],
    [2, () => "."], [3, () => r.pick(["\\\\d", "\\\\w", "\\\\s", "\\\\D", "\\\\W", "\\\\S"])],
    [3, () => `[${r.pick(["", "^"])}${r.list(r.range(1, 3), () => r.pick(["a", "b", "a-c", "0-9", "\\\\d", "\\\\w", "A-Z", "é", " "])).join("")}]`],
    [d > 0 ? 4 : 0, () => { groups++; return `(${alt(d - 1)})`; }],
    [d > 0 ? 2 : 0, () => `(?:${alt(d - 1)})`],
    [d > 0 ? 0.7 : 0, () => { const n = `n${named.length}`; named.push(n); groups++; return `(?<${n}>${alt(d - 1)})`; }],
    [uni ? 0.7 : 0, () => r.pick(["\\\\p{L}", "\\\\p{Lu}", "\\\\P{L}", "\\\\u{1f600}", "\\\\p{Script=Han}"])],
    [0.5, () => r.pick(["\\\\x61", "\\\\u0062", "\\\\t", "\\\\.", "\\\\/"])],
  ])();
  const term = (d) => r.weighted([
    [10, () => atom(d) + r.weighted([[10, ""], [2, "*"], [2, "+"], [2, "?"], [1, `{${r.range(0, 2)},${r.range(2, 4)}}`], [0.5, `{${r.range(0, 3)}}`], [0.5, `{${r.range(0, 2)},}`]]) .replace(/.$/, (m) => m + (r.chance(0.3) ? "?" : ""))],
    [1, () => r.pick(["^", "$", "\\\\b", "\\\\B"])],
    [d > 0 ? 0.8 : 0, () => `(?${r.pick(["=", "!", "<=", "<!"])}${alt(d - 1)})`],
    [groups ? 1 : 0, () => `\\\\${r.range(1, groups)}`],
    [named.length ? 0.5 : 0, () => `\\\\k<${r.pick(named)}>`],
  ])();
  const seq = (d) => r.list(r.range(1, 4), () => term(d)).join("");
  const alt = (d) => r.list(r.weighted([[6, 1], [2, 2], [0.5, 3]]), () => seq(d)).join("|");
  const out = [SHOW + `function M(m) { return m === null ? "null" : m.index + ":" + U(Array.from(m)) + (m.groups ? U(Object.values(m.groups)) : "") + (m.indices ? S(m.indices) : ""); }`];
  for (let k = r.range(3, 8); k > 0; k--) {
    groups = 0;
    named.length = 0;
    const src = alt(3), f = flags;
    const pairs = uni && /\\B|\(\?<?!/.test(src) ? "z" : "\\ud83d\\ude00";
    const inputs = r.list(3, () => `"${r.list(r.range(0, 12), () => r.pick(["a", "b", "c", "A", "1", " ", "é", "\\n", pairs, "ab", "aa", "漢"])).join("")}"`);
    out.push(`{ const e = T(() => { const re = new RegExp("${src}", "${f}"); for (const s of [${inputs}]) { re.lastIndex = ${r.pick([0, 0, 0, 1, 3])}; P(M(re.exec(s)), re.lastIndex); re.lastIndex = 0;`,
      `P(U(s.replace(re, "${r.pick(["<$&>", "$1", "[$`|$']", "$$"])}")), s.search(re), U(s.split(re)), U(s.match(re))); } }); if (e) P(e); }`);
  }
  return out.join("\n");
}

export function json(r) {
  const val = (d) => r.weighted([
    [4, () => small(r)], [2, () => `"${r.list(r.range(0, 5), () => r.pick(["a", "\\n", "\\\"", "é", "\\u2028", "\\ud83d", "\\u0001", "\\\\", "漢"])).join("")}"`], [1, () => r.pick(["null", "true", "false"])], [0.6, () => r.pick(["undefined", "() => 1", "Symbol()", "NaN", "new Date(0)", "Object(1)", "Object('s')", "{ toJSON(k) { return k + '!'; } }", "new Map()", "[, 1]", "1n"])],
    [d > 0 ? 3 : 0, () => `[${r.list(r.range(0, 4), () => val(d - 1)).join(", ")}]`],
    [d > 0 ? 4 : 0, () => `{ ${r.list(r.range(0, 4), (i) => `${r.pick(["a", "b", `"k ${i}"`, i, `"é"`, "toString"])}: ${val(d - 1)}`).join(", ")} }`],
  ])();
  const text = () => {
    let s = JSON.stringify(r.list(r.range(1, 3), () => r.pick([1, -0.5, 1e21, "x\ny", "é\u2028", null, true, [], {}, [1, [2]], { a: { b: [1, { c: 2 }] } }, { "": 1, __proto__: 2, 1: 3, a: 1 }])), null, r.pick([0, 1]));
    if (r.chance(0.6)) for (let i = r.range(1, 2); i > 0; i--) { const p = r.int(s.length); s = s.slice(0, p) + r.pick(["", ",", "\"", "0", "-", ".", "e1", "]", "}", " ", "\\u12", "\\", "\n", "01", "tru", "\t"]) + s.slice(p + r.int(2)); }
    return JSON.stringify(s);
  };
  const out = [SHOW];
  for (let k = r.range(6, 15); k > 0; k--) out.push(r.weighted([
    [3, () => `P(U(T(() => JSON.stringify(${val(3)}${r.pick(["", ", null, 2", `, null, "--"`, `, ["a", "b", 1]`, `, (k, v) => typeof v === "number" ? v + 1 : v`, ", null, 20", ", function (k, v) { return k === 'a' ? undefined : v; }, 1"])}))));`],
    [4, () => `P(T(() => JSON.parse(${text()}${r.pick(["", "", `, (k, v) => (P(k), v)`, `, function (k, v) { return k === "a" ? undefined : Array.isArray(v) ? v.length : v; }`])})));`],
  ])());
  return out.join("\n");
}

export function dates(r) {
  const num = () => r.weighted([[6, () => r.range(-5, 70)], [2, () => r.range(-3000, 300000)], [1, () => r.pick(["NaN", "8.64e15", "8640000000000001", "-1", "1.9", "undefined", "Infinity"])]])();
  const out = [`const D = new Date(${r.weighted([[3, () => r.range(-1e13, 1e13)], [1, () => "8.64e15"], [1, () => "-62198755200000"], [2, () => `Date.UTC(${r.range(-10, 2500)}, ${r.list(r.range(1, 6), num).join(", ")})`]])()});`, `function L() { P(T(() => D.toISOString()), D.getTime(), D.getUTCDay(), D.getUTCFullYear(), D.getUTCMonth(), D.getUTCDate(), D.getUTCHours(), D.getUTCMinutes(), D.getUTCSeconds(), D.getUTCMilliseconds(), D.toUTCString()); }`, "L();"];
  const two = (n) => String(n).padStart(2, "0");
  for (let k = r.range(6, 20); k > 0; k--) out.push(r.weighted([
    [5, () => `D.setUTC${r.pick(["FullYear", "Month", "Date", "Hours", "Minutes", "Seconds", "Milliseconds"])}(${r.list(r.range(1, 1), num).join(", ")}); L();`],
    [1, () => `D.setTime(${r.range(-1e14, 1e14)}); L();`],
    [2, () => `P(Date.UTC(${r.list(r.range(1, 7), num).join(", ")}));`],
    [3, () => `P(Date.parse("${r.pick([`${r.range(1000, 9999)}-${two(r.range(0, 13))}-${two(r.range(0, 32))}`, `${r.range(1000, 9999)}-${two(r.range(1, 12))}-${two(r.range(1, 31))}T${two(r.range(0, 24))}:${two(r.range(0, 60))}:${two(r.range(0, 60))}.${r.int(1000)}Z`, `+0${r.range(10000, 99999)}-01-01T00:00Z`, `-000001-01-01T00:00:00Z`, `-000000-01-01T00:00:00Z`, `2020-02-30T00:00:00Z`, `2020-01-01T00:00:00+0${r.int(9)}:30`, `Thu, 01 Jan 1970 00:00:00 GMT`, "2020-1", "x"])}"));`],
  ])());
  return out.join("\n");
}
