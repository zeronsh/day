const NAMES = ["a", "b", "let", "yield", "await", "async", "of", "get", "set", "static", "arguments", "eval", "enum", "implements", "l\\u0065t", "\\u0061", "aw\\u0061it", "yi\\u0065ld", "new", "undefined", "as", "from", "accessor", "using"];

class Early {
  constructor(r) { this.r = r; }

  name() { return this.r.chance(0.75) ? this.r.pick(["a", "b"]) : this.r.pick(NAMES); }

  pattern(d) {
    const r = this.r, t = () => (d > 0 && r.chance(0.3) ? this.pattern(d - 1) : this.name()) + (r.chance(0.25) ? " = " + this.expr(0) : "");
    return r.pick([
      () => `[${r.list(r.int(3), t).join(", ")}${r.chance(0.2) ? ", ..." + t() : ""}${r.chance(0.15) ? "," : ""}]`,
      () => `{${r.list(r.int(3), () => r.pick([() => this.name() + (r.chance(0.2) ? " = 1" : ""), () => `${this.key()}: ${t()}`])()).join(", ")}${r.chance(0.15) ? ", ..." + this.name() : ""}${r.chance(0.1) ? "," : ""}}`,
    ])();
  }

  key() { return this.r.pick([() => this.name(), () => "0", () => `"${this.r.pick(["a", "__proto__", "constructor", "use strict"])}"`, () => `[${this.expr(0)}]`, () => "__proto__", () => "constructor", () => "#a", () => "1n", () => "08", () => ".5"])(); }
  target(d) { const r = this.r; return r.weighted([[4, () => this.name()], [2, () => `${this.name()}.${this.name()}`], [2, () => this.pattern(d)], [1, () => `(${this.name()})`], [0.7, () => `(${this.pattern(d)})`], [0.5, () => `[(${this.name()})]`], [0.4, () => `{ a: (${this.name()}.b) }`], [0.4, () => `${this.name()}?.b`], [0.3, () => "new.target"], [0.3, () => "import.meta"], [0.2, () => "this"], [0.2, () => "super.a"], [0.3, () => `[...${this.pattern(0)}]`], [0.2, () => `{ ...${this.target(0)} }`], [0.2, () => `${this.name()}\`\``]])(); }

  params() { const r = this.r; return r.list(r.int(3), () => (r.chance(0.3) ? this.pattern(1) : this.name()) + (r.chance(0.2) ? " = " + this.expr(1) : "")).join(", ") + (r.chance(0.1) ? r.pick([", ...a", ",", ", ...a,", ", ...[b]", ", ...a = 1"]) : ""); }
  body(d) { const r = this.r; return `{ ${r.chance(0.2) ? r.pick(['"use strict"; ', "'use strict'\n", '"use\\x20strict"; ', '("use strict"); ', '"\\07"; "use strict"; ', '"a"; "use strict"; ']) : ""}${this.statements(d)} }`; }

  expr(d) {
    const r = this.r, e = () => this.expr(d - 1);
    return r.weighted([
      [3, () => this.name()], [2, () => r.pick(["1", "0", '"s"', "`t`", "07", "08", "0b1", "1_0", "1__0", "0_1", "1n", "01n", '"\\07"', '"\\8"', "`\\07`", "/a/", "/(/", "/a/gg", "/[/]/", "/(?<a>.)\\k<b>/", "/\\u{1}/u", "/{1}/u", "this", "null"])],
      [d > 0 ? 3 : 0, () => `${this.target(d - 1)} ${r.pick(["=", "=", "=", "+=", "??=", "&&=", "**="])} ${e()}`],
      [1, () => `${this.target(0)}++`], [1, () => `--${this.target(0)}`], [0.7, () => `delete ${this.target(0)}`], [0.5, () => `typeof ${this.target(0)}`],
      [d > 0 ? 2 : 0, () => `${e()} ${r.pick(["+", "**", "??", "||", "&&", "in", "instanceof", "<", ",", "/"])} ${e()}`], [d > 0 ? 0.7 : 0, () => `-${e()} ** ${e()}`], [d > 0 ? 1 : 0, () => `(${e()})`], [d > 0 ? 0.6 : 0, () => `${e()} ? ${e()} : ${e()}`],
      [1, () => `yield ${r.pick(["", "* "])}${this.name()}`], [1, () => `await ${this.name()}`], [0.4, () => "yield"], [0.4, () => "await"], [0.3, () => "new.target"], [0.3, () => "super.a"], [0.3, () => "super()"], [0.4, () => "import('a')"], [0.2, () => "new import('a')"], [0.2, () => "import.meta"],
      [d > 0 ? 2 : 0, () => `${r.pick(["", "", "async "])}(${this.params()}) =>${r.chance(0.05) ? "" : " "}${r.chance(0.5) ? this.body(d - 1) : e()}`], [d > 0 ? 1 : 0, () => `${r.pick(["", "async "])}${this.name()}${r.chance(0.05) ? "\n" : " "}=> ${e()}`],
      [d > 0 ? 1.5 : 0, () => `${r.pick(["", "async "])}function${r.pick(["", "*"])} ${r.pick(["", this.name()])}(${this.params()}) ${this.body(d - 1)}`],
      [d > 0 ? 1.5 : 0, () => `({ ${r.list(r.range(1, 3), () => r.pick([() => `${r.pick(["", "*", "async ", "async *", "get ", "set "])}${this.key()}(${this.params()}) ${this.body(d - 1)}`, () => `${this.key()}: ${e()}`, () => this.name(), () => `${this.name()} = 1`, () => `...${e()}`])()).join(", ")} })`],
      [d > 0 ? 1.2 : 0, () => this.klass("", d - 1)], [0.5, () => `new ${this.name()}?.a`], [0.4, () => `${this.name()}?.a\`\``], [0.4, () => `async(${this.name()})`], [0.3, () => `#a in ${this.name()}`],
    ])();
  }

  klass(name, d) { const r = this.r; return `class ${name}${r.chance(0.2) ? ` extends ${r.pick(["a", "b", "null", "(a, b)", "a ?? b", "() => {}"])}` : ""} { ${r.list(r.int(4), () => r.pick([() => `${r.pick(["", "static "])}${r.pick(["", "", "*", "async ", "async *", "get ", "set "])}${this.key()}(${this.params()}) ${this.body(d)}`, () => `${r.pick(["", "static "])}${this.key()}${r.chance(0.5) ? " = " + this.expr(d) : ""}${r.pick([";", ";", "\n"])}`, () => `static { ${this.statements(d)} }`, () => `${r.pick(["get", "set", "static", "async", "accessor"])}${r.pick([";", "\n", " = 1;"])}`])()).join(" ")} }`; }

  statements(d) { return this.r.list(this.r.range(0, 2), () => this.statement(d)).join(this.r.pick([" ", " ", "\n"])); }

  statement(d) {
    const r = this.r, e = () => this.expr(d), s = () => this.statement(d - 1), deep = d > 0 ? 1 : 0;
    return r.weighted([
      [3, () => `${e()};`], [1, () => `${e()}\n`], [3, () => `${r.pick(["var", "let", "const", "let", "const"])} ${r.chance(0.3) ? this.pattern(1) : this.name()}${r.chance(0.7) ? " = " + e() : ""};`],
      [2 * deep, () => `${r.pick(["", "", "async "])}function${r.pick(["", "", "*"])} ${this.name()}(${this.params()}) ${this.body(d - 1)}`], [deep, () => this.klass(this.name(), d - 1)],
      [2 * deep, () => `{ ${this.statements(d - 1)} }`], [2 * deep, () => `if (${e()}) ${s()}${r.chance(0.4) ? ` else ${s()}` : ""}`], [1.5 * deep, () => `${this.name()}: ${s()}`],
      [1.2, () => `${r.pick(["break", "continue"])}${r.chance(0.5) ? " " + this.name() : ""};`], [0.7, () => `return ${e()};`], [0.4, () => `throw${r.pick([" ", " ", "\n"])}${e()};`],
      [2.5 * deep, () => `for ${r.pick(["", "", "", "await "])}(${r.weighted([[3, () => `${r.pick(["var ", "let ", "const ", "", "let\n"])}${r.chance(0.3) ? this.pattern(1) : this.name()}${r.chance(0.12) ? " = 1" : ""}`], [2, () => this.target(1)]])()} ${r.pick(["of", "in"])} ${e()}) ${s()}`],
      [1.2 * deep, () => `for (${r.pick(["", "var a = 1", "let a", "const a", "let", "async", "let [a] = b", "a in b"])}; ${r.pick(["", e()])}; ) ${s()}`], [0.8 * deep, () => `while (${e()}) ${s()}`], [0.6 * deep, () => `do ${s()} while (${e()})${r.pick([";", " "])}`],
      [1.2 * deep, () => `switch (${e()}) { ${r.list(r.int(4), () => r.pick([`case ${e()}: `, "default: "]) + this.statements(d - 1)).join(" ")} }`],
      [1.5 * deep, () => `try { ${this.statements(d - 1)} } ${r.weighted([[3, () => `catch (${r.chance(0.4) ? this.pattern(1).replace(/\blet\b|l\\u0065t/g, "a") : this.name()}) { ${this.statements(d - 1)} }`], [1, () => "catch { }"], [1, () => "finally { }"]])()}`],
      [0.5 * deep, () => `with (${e()}) ${s()}`], [0.3, () => "debugger;"], [0.3, () => ";"], [0.3, () => "<!-- a\n"], [0.2, () => "--> a\n"], [0.2, () => r.pick(["import a from 'a';", "export var a;", "import 'a';", "let\na;", "let\n[a] = b;", "using a = b;", "async\nfunction a() {}", "a: function b() {}", "if (a) function b() {}"])],
    ])();
  }
}

export function early(r) {
  const out = [`function parses(t, F, text) { var v = 1; try { F(text); } catch (e) { v = e.name; } if (v !== 1) OUT.push(t); else OK.push(t); }`, `var OUT = [], OK = [];`, `var G = Object.getPrototypeOf(function* () {}).constructor, A = Object.getPrototypeOf(async function () {}).constructor;`];
  for (let i = 0; i < 10; i++) {
    const g = new Early(r), text = r.weighted([[4, () => g.statements(2)], [2, () => g.statement(1)], [2, () => g.statement(2)]])();
    out.push(`parses(${i}, ${r.weighted([[5, () => "Function"], [1, () => "G"], [1, () => "A"]])()}, ${JSON.stringify((r.chance(0.15) ? '"use strict"; ' : "") + text)});`);
  }
  out.push(`P(OUT.join(" "));`, `P(OK.length + OUT.length);`);
  return out.join("\n");
}
