const NAMES = ["a", "b", "c", "f", "g", "arguments", "eval2", "x"];

class Scope {
  constructor(r, strict) { this.r = r; this.strict = strict; this.id = 0; this.loops = 0; this.fns = 0; this.names = r.some(NAMES, 0.5).concat("a").slice(0, 4); }

  name() { return this.r.pick(this.names); }
  bound() { const n = this.name(); return this.strict && n === "arguments" ? "a" : n; }
  mark() { return `"m${this.id++}"`; }

  expr(d) {
    const r = this.r, n = () => this.name(), e = () => this.expr(d - 1);
    return r.weighted([
      [4, n], [2, () => this.mark()], [1.5, () => `typeof ${n()}`],
      [d > 0 ? 2 : 0, () => { const n = this.bound(); return `(${n} = ${e().replace(new RegExp(`\\bvar(?= [^;]*\\b${n}\\b)`, "g"), "let")})`; }],
      [d > 0 ? 1 : 0, () => `(${this.bound()} ${r.pick(["+=", "??=", "||=", "&&="])} ${e()})`],
      [d > 0 ? 2 : 0, () => `(() => ${e()})()`],
      [d > 0 ? 1.5 : 0, () => `L(() => ${e()})`],
      [d > 0 ? 1.5 : 0, () => `(function ${r.chance(0.6) ? n() : ""}(${this.params(d - 1)}) {${this.directive()}\n${this.body(d - 1, 2)}\n})(${r.list(r.int(3), e).join(", ")})`],
      [d > 0 ? 1.5 : 0, () => `eval(${JSON.stringify(this.evaluated(d - 1))})`],
      [d > 0 ? 0.4 : 0, () => `(0, eval)(${JSON.stringify(this.expr(0))})`],
      [d > 0 ? 0.5 : 0, () => `(class ${r.chance(0.6) ? n() : ""} { static s = ${e()}; static [${this.mark()}] = ${e()}; static m() { return ${e()}; } static { L(${e()}); } }).m()`],
      [d > 0 ? 0.4 : 0, () => `[...(function* (${this.params(d - 1)}) { yield ${e()}; yield ${e()}; })(${e()})]`],
      [d > 0 ? 0.6 : 0, () => `T(() => { ${this.body(d - 1, 1)} })`],
      [0.6, () => `delete ${n()}`.replace(/^/, "(").replace(/$/, ")")],
      [0.7, () => r.pick(["arguments.length", "arguments[0]", "(arguments[0] = 'z')", "this === undefined", "new.target === undefined"])],
      [d > 0 ? 0.4 : 0, () => `[${this.bound()}, ${this.bound()}] = [${e()}, ${e()}]`.replace(/^/, "(").replace(/$/, ")")],
      [d > 0 ? 0.3 : 0, () => `({ ${n()}, m(${this.params(0)}) { return ${e()}; } }).m(${e()})`],
    ])();
  }

  evaluated(d) {
    const r = this.r, n = () => this.bound(), e = () => this.expr(d);
    return r.pick([
      () => e(), () => `var ${n()} = ${e()}`, () => `var ${n()}; ${e()}`, () => `function ${n()}() { return ${e()}; } ${e()}`, () => `let ${n()} = ${e()}; ${e()}`, () => `const ${n()} = ${e()}; L(() => ${e()})`,
      () => `{ function ${n()}() { return ${this.mark()}; } } ${e()}`, () => `if (1) { function ${n()}() {} } typeof ${this.name()}`, () => `for (var ${n()} of [1, 2]); ${e()}`, () => `"use strict"; var ${n()} = 1; ${e()}`, () => `class ${n()} {} typeof ${this.name()}`, () => this.body(d, 2),
      () => `try { throw 1 } catch (${n()}) { var ${n()} = 2; } ${e()}`,
    ])();
  }

  directive() { return !this.strict && this.r.chance(0.12) ? ` "use strict";` : ""; }

  params(d) {
    const r = this.r, n = () => this.bound();
    return r.list(r.pick([0, 0, 1, 1, 2, 3]), () => r.weighted([
      [4, n], [2, () => `${n()} = ${this.expr(d)}`], [0.7, () => `{ ${n()} = ${this.expr(d)} } = {}`], [0.5, () => `[${n()}] = [${this.expr(0)}]`], [0.6, () => `${n()} = () => ${this.expr(0)}`], [0.4, () => `${n()} = eval(${JSON.stringify(this.evaluated(0))})`],
    ])()).join(", ") + (r.chance(0.08) ? `, ...${n()}`.replace(/^, /, r.chance(0.5) ? "z0, " : "z1, ") : "");
  }

  statement(d) {
    const r = this.r, n = () => this.bound(), e = () => this.expr(d), i = () => "i" + this.loops++;
    return r.weighted([
      [5, () => `L(${e()});`], [3, () => `var ${n()}${r.chance(0.8) ? ` = ${e()}` : ""};`], [2, () => `let ${n()}${r.chance(0.8) ? ` = ${e()}` : ""};`], [1.5, () => `const ${n()} = ${e()};`],
      [3, () => `function ${n()}(${this.params(0)}) {${this.directive()} ${d > 0 ? this.body(d - 1, 2) : `return ${this.expr(0)};`} }`],
      [0.7, () => `class ${n()} { static v = ${this.expr(0)}; }`],
      [1.5, () => `${n()} = ${this.expr(0)};`],
      [1, () => `eval(${JSON.stringify(this.evaluated(d > 0 ? d - 1 : 0))});`],
      [d > 0 ? 3 : 0, () => `{ ${this.body(d - 1, 3)} }`],
      [d > 0 ? 1.5 : 0, () => `if (${r.pick(["1", e()])}) { ${this.body(d - 1, 2)} }${r.chance(0.3) ? ` else { ${this.body(d - 1, 1)} }` : ""}`],
      [0.6, () => `if (1) function ${n()}() { return ${this.mark()}; }`],
      [d > 0 ? 2 : 0, () => `try { ${this.body(d - 1, 2)} throw ${e()}; } catch${r.chance(0.85) ? ` (${r.pick([n(), n(), `{ ${n()}: q1 }`, `[q2]`])})` : ""} { ${this.body(d - 1, 3)} }${r.chance(0.3) ? ` finally { ${this.body(d - 1, 1)} }` : ""}`],
      [d > 0 ? 2 : 0, () => { const v = i(); return `for (${r.pick(["let", "var", "let"])} ${n()} = 0, ${v} = 0; ${v} < 2; ${v}++) { ${this.body(d - 1, 2)} }`; }],
      [d > 0 ? 1.2 : 0, () => `for (${r.pick(["let", "var", "const"])} ${r.pick([n(), `[${n()}]`, `{ length: ${n()} = 1 }`])} of [${e()}, "zz"]) { ${this.body(d - 1, 2)} }`],
      [d > 0 ? 0.8 : 0, () => `for (${r.pick(["let", "var", "const", ""])} ${n()} in { p: 1, q: 2 }) { ${this.body(d - 1, 2)} }`],
      [d > 0 ? 1.2 : 0, () => { const v = this.name(); return `switch (${r.pick(["1", "2", e()])}) { case 1: ${this.body(d - 1, 1)} case ${r.pick(["2", this.expr(0)])}: ${this.body(d - 1, 2)} ${r.chance(0.4) ? "break;" : ""} default: L(typeof ${v}); }`; }],
      [d > 0 && !this.strict ? 1 : 0, () => `with ({ ${this.name()}: ${e()}, ${this.name()}: ${this.mark()} }) { ${this.body(d - 1, 2)} }`],
      [0.4, () => `var { ${n()}, ${n()}: ${n()} = ${e()} } = { ${this.name()}: ${e()} };`],
      [d > 0 ? 0.4 : 0, () => `${r.pick(["l1", "l2"])}: for (;;) { ${this.body(d - 1, 1)} break; }`],
      [0.6, () => `L(typeof ${this.name()}, T(() => ${this.name()}));`],
    ])();
  }

  body(d, most) { return this.r.list(this.r.range(1, most), () => this.statement(d)).join("\n"); }
}

export function scopes(r) {
  const out = [
    `var LOG = [];`,
    `function show(v) { if (typeof v === "function") { if (LOG.busy) return "fn"; LOG.busy = 1; try { return "fn:" + S(v(), 1); } catch (e) { return "fn!" + E(e); } finally { LOG.busy = 0; } } if (Object.prototype.toString.call(v) === "[object Arguments]") return "args" + v.length; return S(v, 1); }`,
    `var L = (...v) => { if (LOG.length < 50) LOG.push(...v.map(show)); return v[0]; };`,
    `function run(t, make, ...args) { LOG = []; var v = T(() => make()); if (typeof v !== "function") return P(t, v); v = T(() => show(v(...args))); P(t, String(v).slice(0, 300), LOG.join().slice(0, 700)); for (const n of ${JSON.stringify(NAMES)}) delete globalThis[n]; }`,
  ];
  for (let i = r.range(6, 14); i > 0; i--) {
    const strict = r.chance(0.12), s = new Scope(r, strict);
    const text = `${strict ? `"use strict"; ` : ""}return ${r.pick(["function", "function", "function", "function*"]).replace("function*", "function")} ${r.chance(0.4) ? s.bound() : ""}(${s.params(1)}) {${s.directive()}\n${s.body(r.range(1, 2), 5)}\nreturn ${s.expr(1)};\n};`;
    out.push(`run(${i}, () => Function(${JSON.stringify(text)})()${r.list(r.int(4), () => `, ${r.pick(["1", "'arg'", "undefined", "{}", "null"])}`).join("")});`);
  }
  return out.join("\n");
}
