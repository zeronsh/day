import { small } from "./common.mjs";
import { Lang } from "./lang.mjs";

export function iterators(r) {
  const out = [`const log = []; const W = (...v) => { P(...v, log.join()); log.length = 0; };`,
    `function I(n, name, o) { o = o || {}; return { [Symbol.iterator]() { let i = 0; log.push(name); const it = { next(v) { log.push("n" + i + (v === undefined ? "" : S(v))); if (o.throwAt === i) { i++; throw new RangeError("next"); } if (o.badAt === i) return 5; return i < n ? { value: i++, done: false } : { value: "end", done: true }; } }; if (!o.noReturn) it.return = function (v) { log.push("r" + S(v)); if (o.returnThrows) throw new EvalError("ret"); return o.returnBad ? 1 : { value: v, done: true }; }; if (o.throwMethod) it.throw = function (e) { log.push("t" + S(e)); return { value: "thrown", done: o.throwDone }; }; return it; } }; }`];
  let id = 0;
  const src = (d = 1) => r.weighted([
    [6, () => `I(${r.range(0, 5)}, "i${id++}"${r.chance(0.35) ? `, { ${r.some([`throwAt: ${r.int(4)}`, `badAt: ${r.int(4)}`, "noReturn: true", "returnThrows: true", "returnBad: true", "throwMethod: true", "throwDone: true"], 0.3).join(", ")} }` : ""})`],
    [2, () => `[${r.list(r.range(0, 4), () => small(r)).join(", ")}]`], [1, () => `"a\\u{1f600}b"`], [1, () => `new Set([1, 2, ${r.int(4)}])`], [1, () => `new Map([[1, 2], [${r.int(4)}, 4]]).${r.pick(["keys", "values"])}()`],
    [d > 0 ? 2 : 0, () => `(function* () { try { ${r.list(r.range(1, 3), () => r.pick([`yield ${small(r)};`, `yield* ${src(d - 1)};`, `log.push(S(yield "y"));`])).join(" ")} ${r.pick(["", "return 7;", "throw new TypeError();"])} } ${r.pick([`finally { log.push("gf"); }`, `finally { yield "late"; }`, `catch (e) { log.push(E(e)); }`])} })()`],
    [d > 0 ? 2 : 0, () => `Iterator.from(${src(d - 1)}).${r.pick(["map((x) => [x])", `filter((x) => x !== ${r.int(3)})`, `take(${r.int(5)})`, `drop(${r.int(4)})`, "flatMap((x) => [x, x])", `map((x) => { if (x === ${r.int(4)}) throw new URIError(); return x; })`])}`],
    [0.3, () => r.pick(["5", "null", "{}", "{ [Symbol.iterator]: 1 }", "{ [Symbol.iterator]: () => 2 }", "{ [Symbol.iterator]: () => ({}) }"])],
  ])();
  const pat = () => r.pick(["[a]", "[a, b]", "[, b]", "[a, ...b]", "[...b]", "[]", "[a = (log.push('d'), 1), b = 2]", "[[a]]", "[{ length: a }, b]", "[...[a, b]]"]);
  const use = () => r.weighted([
    [4, () => `let n = 0; for (${r.pick(["const x", "let x", "var x"])} of ${src()}) { log.push("b" + S(x)); ${r.pick(["", `if (n++ === ${r.int(4)}) ${r.pick(["break;", "return 'R';", "throw new TypeError();", "continue;"])}`, `try { if (n++ === ${r.int(3)}) break; } finally { log.push("f"); }`])} }`],
    [3, () => `let a, b; ${pat()} = ${src()}; return [a, b];`], [2, () => `const f = (${pat()}) => { log.push("body"); }; return f(${src()});`], [1, () => `let a, b; for (${pat()} of [${src()}, ${src()}]) log.push(S(a)); return b;`],
    [2, () => `return [${r.pick(["", "0, "])}...${src()}, ...${src()}];`], [1, () => `return Math.max(...${src()});`], [1, () => `return Array.from(${src()}${r.chance(0.5) ? `, (x, i) => { if (i === ${r.int(4)}) throw new TypeError(); return i; }` : ""});`],
    [1, () => `return new ${r.pick(["Set", "Map"])}(${src()});`], [1, () => `return Iterator.from(${src()}).${r.pick(["toArray()", "reduce((x, y) => x + '' + y)", "some((x) => x === 2)", "every((x) => x !== 2)", "find((x) => x === 1)", "forEach((x) => { log.push(S(x)); })"])};`],
    [2, () => { const v = "g" + id++; return `const ${v} = (function* () { const q = yield* ${src()}; yield q; })(); return [${r.list(r.range(1, 5), () => `T(() => ${v}.${r.weighted([[4, `next(${r.int(9)})`], [1, `return(${r.int(9)})`], [1, `throw(${r.int(9)})`]])})`).join(", ")}];`; }],
    [1, () => `o: for (const x of ${src()}) for (const y of ${src()}) { log.push(S(x) + S(y)); ${r.pick(["continue o;", "break o;", "break;", ""])} }`],
    [0.6, () => `return Object.fromEntries(${src()});`], [0.6, () => `return Object.groupBy(${src()}, (x) => S(x));`],
  ])();
  for (let i = r.range(6, 14); i > 0; i--) out.push(`W(T(() => { ${use()} }));`);
  return out.join("\n");
}

export function async(r) {
  const out = [`const L = []; const lg = (...a) => { L.push(a.map((x) => S(x)).join(" ")); };`, `const tick = async (n, v) => { for (let i = 0; i < n; i++) await 0; return v; };`, `const thenable = (v, n) => ({ then(r, j) { lg("then", v); n ? r(v) : j(v); } });`];
  let id = 0;
  const p = (d = 2) => r.weighted([
    [2, () => small(r)], [3, () => `tick(${r.range(0, 4)}, ${r.int(9)})`], [1.5, () => `Promise.resolve(${d ? p(d - 1) : 1})`], [1, () => `Promise.reject(${r.int(9)})`], [1.5, () => `thenable(${r.int(9)}, ${r.int(3)})`], [1, () => `new Promise((r, j) => { ${r.pick(["r", "j"])}(${d ? p(d - 1) : 2}); ${r.pick(["", "throw 1;", "r(5);"])} })`],
    [d ? 1.5 : 0, () => `Promise.${r.pick(["all", "allSettled", "race", "any"])}([${r.list(r.range(0, 3), () => p(d - 1)).join(", ")}])`],
    [d ? 1.5 : 0, () => `(async () => { ${body(d - 1)} })()`], [d ? 1 : 0, () => `Promise.resolve(${p(d - 1)}).${r.pick([`then((x) => ${p(d - 1)})`, `catch((x) => ${p(d - 1)})`, `finally(() => ${p(d - 1)})`, `then(null, () => 3)`])}`],
  ])();
  const body = (d) => r.list(r.range(1, 3), () => { const t = `"s${id++}"`; return r.weighted([
    [3, () => `lg(${t}, await ${p(d)});`], [1, () => `await ${p(d)};`], [2, () => `try { lg(${t}, await ${p(d)}); } catch (e) { lg(${t}, "c", E(e)); } ${r.chance(0.4) ? `finally { ${r.chance(0.5) ? `await ${p(0)};` : ""} lg("f"); }` : ""}`],
    [1, () => `for (let i = 0; i < ${r.range(1, 3)}; i++) { await ${p(0)}; lg(${t}, i); }`], [1, () => `return ${r.pick(["", "await "])}${p(d)};`], [0.7, () => `throw ${r.int(9)};`],
    [1.2, () => `for await (const x of ${r.chance(0.5) ? gen(d) : `[${p(0)}, ${p(0)}]`}) { lg(${t}, x); ${r.pick(["", "", "break;", "await 0;", "throw 6;"])} }`],
    [1, () => `{ const g = ${gen(d)}; ${r.list(r.range(1, 4), () => `g.${r.weighted([[5, "next"], [1, "return"], [1, "throw"]])}(${r.chance(0.3) ? p(0) : r.int(9)}).then((x) => lg(${t}, x), (e) => lg(${t}, "x", E(e)));`).join(" ")} }`],
  ])(); }).join(" ");
  const gen = (d) => {
    const s = r.list(r.range(1, 3), () => r.pick([`yield ${p(0)};`, `lg("g", yield ${r.int(9)});`, d > 0 ? `yield* ${r.chance(0.5) ? gen(d - 1) : `[${p(0)}]`};` : "yield 1;", `await ${p(0)};`, "return 5;"])).join(" ");
    return `(async function* () { ${r.chance(0.5) ? s : `try { ${s} } finally { lg("gf"); ${r.pick(["", "await 0;", "yield 'z';"])} }`} })()`;
  };
  for (let i = r.range(2, 6); i > 0; i--) out.push(`(async () => { ${body(2)} })().then((x) => lg("done${i}", x), (e) => lg("fail${i}", E(e)));`);
  out.push(`lg("sync");`, `{ let n = 150; const pump = () => { if (--n) Promise.resolve().then(pump); else for (const l of L) print(l); }; pump(); }`);
  return out.join("\n");
}

export function gc(r) {
  const out = [`function junk(n) { let k = null; for (let i = 0; i < n; i++) k = { i, prev: i % 8 ? k : null, a: [i, "j" + i], f: () => k }; return k; }`, `function chk(o) { return o.id + o.in.v + o.arr[1] + o.s.length + o.f(); }`,
    `function mk(id) { let c = id; return { id, in: { v: id * 2 }, arr: [id, id + 1, id + 0.5], s: "s" + id + "t", f: () => c++ }; }`];
  const n = () => r.pick([3, 40, 400, 2000]), j = () => `junk(${n()})`, m = () => `mk(${r.int(100)})`;
  const val = () => r.weighted([[4, () => `chk((${j()}, ${m()}))`], [2, () => `[${m()}, ${j()}, ${m()}].map((o) => o.id ?? 0).join()`], [2, () => `((a, b, c) => (${j()}, chk(a) + chk(c)))(${m()}, ${j()}, ${m()})`], [1, () => `("r" + ${r.int(99)} + ${j()}.a[1] + (${j()}, "e")).length`], [1, () => `[...(function* () { const k = ${m()}; yield chk(k); ${j()}; yield chk(k); })()]`], [1, () => `new (class { #p = ${m()}; constructor() { ${j()}; this.r = chk(this.#p); } })().r`], [1, () => `[3, 1, 2].map(mk).sort((x, y) => (junk(20), x.id - y.id)).map(chk)`], [1, () => `"a-b-c".split("-").map((s) => (${j()}, s + s)).join("")`], [1, () => `JSON.stringify([${m()}, { toJSON() { ${j()}; return ${m()}; } }]).length`], [1, () => `Object.entries((${j()}, ${m()})).length`], [1, () => `({ ...${m()}, x: ${j()} }).in.v`], [1, () => `(() => { try { ${j()}; throw ${m()}; } catch (e) { ${j()}; return chk(e); } finally { ${j()}; } })()`], [1, () => `((...a) => (${j()}, a.length + chk(a[1])))(${j()}, ${m()}, 1)`], [1, () => `mk.bind(null, 5)().s + Reflect.construct(Array, [${j()}, ${m()}])[1].s`]])();
  out.push(`const O = []; for (let i = 0; i < 200; i++) O.push(mk(i)); const M = new Map(), W = new WeakMap(), D = {};`);
  for (let i = r.range(4, 12); i > 0; i--) out.push(r.weighted([
    [5, () => `P(T(() => ${val()}));`], [2, () => `for (let i = 0; i < 200; i += ${r.range(1, 9)}) O[i] = ${r.pick(["mk(i + 1)", "{ ...O[i] }", "Object.assign(mk(i), { x: junk(3) })"])};`], [2, () => `${j()}; P(O.reduce((s, o) => s + o.in.v + o.arr[2], 0));`],
    [1.5, () => `for (let i = 0; i < 100; i++) { M.set("k" + i % ${r.range(3, 60)}, mk(i)); if (i % 3 === 0) M.delete("k" + i % 11); D["d" + i % 50] = mk(i); W.set(O[i], mk(i)); }`], [1, () => `P([...M].map(([k, o]) => k + o.id).join(), Object.keys(D).length, W.get(O[5])?.id);`],
    [1, () => `{ let s = ""; for (let i = 0; i < ${r.range(10, 3000)}; i++) s ${r.pick(['+= "x" + i', '= "y" + s'])}; ${j()}; P(s.length, s.slice(5, 25), s.charCodeAt(s.length >> 1)); }`], [1, () => `{ let l = null; for (let i = 0; i < ${r.pick([100, 5000])}; i++) l = { l, i }; ${j()}; let t = 0; for (let p = l; p; p = p.l) t += p.i; P(t); }`],
    [1, () => `{ const fs = []; for (let i = 0; i < 50; i++) { const o = mk(i); let q = i; fs.push(() => o.id + q++); } ${j()}; P(fs.map((f) => f() + f()).join()); }`], [0.5, () => `{ const g = (function* () { let k = mk(1); for (;;) { yield chk(k); k = mk(k.id + 1); } })(); for (let i = 0; i < 6; i++) { P(g.next()); junk(100); } }`],
  ])());
  return out.join("\n");
}

const TOKEN = /"(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\$]|\\.)*`|[A-Za-z_$][\w$]*|\d[\w.]*|=>|\.\.\.|[*&|?]{2}=?|>>>?=?|<<=?|[=!]==?|[-+*/%&|^<>]=|\+\+|--|\?\.|#\w+|\s+|./gs;
const WORDS = ["let", "const", "var", "class", "function", "async", "await", "yield", "return", "break", "continue", "for", "of", "in", "if", "else", "static", "get", "set", "super", "this", "new", "new.target", "delete", "typeof", "extends", "arguments", "eval", "switch", "case", "default", "try", "catch", "finally", "throw", "with", "do", "while", "x", "a", "0", "1n", "08", "\"use strict\";", "`${", "}`", "/a/g", "=>", "=", "==", "+", "-", "++", "...", ",", ";", ":", "?", "?.", "??", "||", "&&", "**", "(", ")", "[", "]", "{", "}", "*", "#p", ".", "\n", "import", "export", "enum", "null", "\\u0061", "@"];
const SNIPPETS = ["function f(a, b = a) { 'use strict'; return a; }", "class A extends B { #p = 1; static m() { return super.x; } get p() { return this.#p; } }", "for (let i = 0, j; i < 3; i++) { continue; }", "for (const [a, { b }] of c) break;", "l: while (1) { break l; }", "x = async (a, b) => await a;", "function* g() { yield* a; yield; }", "({ a, b: [c], ...d } = e);", "({ get a() { return 1; }, set a(v) {}, async *b() {}, [c]: 1, 'd': 2, 3: 4 });", "try { a; } catch ({ b }) { c; } finally { d; }", "switch (a) { case 1: let b; default: function f() {} }", "a?.b?.[c]?.(d) ?? e;", "var { a = 1, ...b } = c, [d, , ...e] = f;", "if (a) function f() {} else ;", "a = b ? (c, d) : e => f;", "do a++; while (b) c;", "async function f() { for await (const x of y) await z; }", "new a.b(c)(d); new.target;", "`a${b}c${`d${e}`}`; f`x${1}`;", "a = /[/]\\/(?<n>b)/gu.test(c) / d / e;", "let async; async = 1; async\n(x)", "({ async, await: 1, get, set });", "a ** -b; (-a) ** b; delete a.b; typeof a; void 0;", "class C { static { var a; } static async *#m() {} 'constructor'() {} }", "with (a) b;", "var let_ = 1, yield_; label: for (;;) { continue label; }", "0b11 + 0o7 + 1_0 + .5 + 5. + 0xf;", "(a, b) => { a; }; () => ({}); a => b => c;"];

export function syntax(r) {
  const cases = r.list(r.range(25, 60), () => {
    let s = r.chance(0.7) ? r.pick(SNIPPETS) : new Lang(r, "mixed").stmts(1, 2).join("\n");
    if (s.length > 600) s = r.pick(SNIPPETS);
    const t = s.match(TOKEN);
    for (let k = r.weighted([[5, 1], [3, 2], [1, 4]]); k > 0; k--) {
      const i = r.int(t.length), j = r.int(t.length);
      r.pick([() => t.splice(i, 1), () => t.splice(i, 0, " ", r.pick(WORDS), " "), () => (t[i] = " " + r.pick(WORDS) + " "), () => ([t[i], t[j]] = [t[j] ?? "", t[i] ?? ""]), () => t.splice(i, 0, t[j] ?? ""), () => t.splice(i, r.range(1, 5))])();
    }
    if (r.chance(0.15)) t.unshift(`"use strict"; `);
    return t.join("");
  }).filter((s) => !/import|export|@/.test(s) || r.chance(0.1));
  return `const C = [\n  ${cases.map((s) => JSON.stringify(s)).join(",\n  ")},\n];\nfor (const s of C) { let v; try { new ${r.pick(["Function", "Function", "(async () => {}).constructor", "(function* () {}).constructor"])}(s); v = "ok"; } catch (e) { v = e instanceof SyntaxError ? "SyntaxError" : E(e); } P(s, v); }`;
}
