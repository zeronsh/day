const READ = ["arguments.length", "arguments.length", "arguments.length", "(arguments.length)", "arguments?.length", "arguments['length']", "(0, arguments).length", "arguments[`length`]"];
const OTHER = ["arguments", "arguments[0]", "arguments[p]", "[...arguments]", "(arguments.callee === f0)", "Object.keys(arguments)", "eval('arguments.length')", "eval('p = 7')", "typeof arguments", "arguments.missing", "arguments?.[1]"];
const WRITE = ["arguments.length = V", "arguments.length++", "--arguments.length", "arguments.length += V", "arguments.length ??= V", "arguments.length &&= V", "[arguments.length] = [V]", "({ a: arguments.length = V } = {})", "[...arguments.length] = 'ab'", "arguments[0] = V", "[arguments[0]] = [V]", "delete arguments.length", "delete arguments[0]", "arguments = V", "arguments = { length: V }"];

class Counted {
  constructor(r) { this.r = r; this.others = r.chance(0.35); this.level = 0; this.yields = false; }

  read() {
    const r = this.r;
    if (this.others && r.chance(0.15)) return r.pick(OTHER);
    if (this.others && r.chance(0.12)) return `(${r.pick(WRITE).replace("V", () => r.pick(["1", "p", "'s'", "() => 5"]))})`;
    return r.pick(READ);
  }

  inner(d) { const was = this.yields; this.yields = false; const text = this.expr(d); this.yields = was; return text; }

  expr(d) {
    const r = this.r, n = () => this.read(), e = () => (d > 0 ? this.expr(d - 1) : r.pick([n, () => r.pick(["p", "q", "1", "2", "undefined", "'k'"])])());
    return r.weighted([
      [5, n], [1.5, () => r.pick(["p", "q", "3"])],
      [2, () => `${n()}${r.pick(["()", "?.()", "?.(1, 2)", `(${e()})`, `(...[${e()}])`, "?.toString()", ".toString?.()", "?.missing?.()", ".toFixed(1)", "?.['toFixed'](1)", ".missing", "?.[0]", ".valueOf().x"])}`],
      [0.3, () => `${r.pick(READ.filter((x) => !x.includes("?")))}\`x\``],
      [0.5, () => `new ${r.pick(["arguments.length", "(arguments.length)", "arguments.length()"])}`],
      [2, () => `(${e()} ${r.pick(["+", "-", "*", "<", ">", "===", "==", "!=", "|", "&", ">>>", "&&", "||", ",", "%", "**"])} ${e()})`.replace(/\((\S.*) \*\*/, "(($1) **")],
      [1, () => `(${n()} ?? ${e()})`], [1, () => `(${e()} ? ${e()} : ${e()})`], [0.6, () => `${r.pick(["typeof ", "!", "-", "~", "void ", "+"])}(${e()})`], [0.6, () => `typeof ${n()}`],
      [1, () => `(p ${r.pick(["=", "+=", "??=", "||="])} ${e()})`], [0.7, () => `[${e()}, ...[${n()}], ${e()}]`], [0.6, () => `({ a: ${n()}, [${n()}]: ${e()} })`], [0.6, () => `\`\${${n()}}\${${e()}}\``],
      [0.7, () => `([p = ${n()}, q] = [${e()}, ${n()}], p)`], [0.7, () => `(() => ${this.inner(Math.max(0, d - 1))})()`], [0.5, () => `((z = ${n()}) => [z, ${n()}])()`], [0.5, () => `L(${e()}, ${n()})`], [0.4, () => `[1, 2, 3][${n()}]`], [0.4, () => `(${n()} in [1, 2])`],
      [this.level < 2 && d > 0 ? 0.7 : 0, () => `(${this.fn(d - 1)})(${this.args()})`], [this.yields ? 0.8 : 0, () => `(yield ${n()})`],
    ])();
  }

  statement(d) {
    const r = this.r, e = () => this.expr(1), block = () => `{ ${r.list(r.int(3), () => this.statement(d - 1)).join(" ")} }`;
    return r.weighted([
      [3, () => `L(${e()});`], [1.5, () => `L(T2(() => ${this.inner(1)}));`], [1, () => `${e()};`.replace(/^(\{|function|class|\()/, ";$1")], [0.5, () => `var arg${r.int(3)} = ${e()};`],
      [d > 0 ? 1 : 0, () => `if (${e()}) ${block()} else ${block()}`], [d > 0 ? 1 : 0, () => `for (let i = 0; i < ${r.pick(["arguments.length", "arguments.length && 2"])} && i < 6; i++) ${block()}`],
      [d > 0 ? 0.6 : 0, () => `switch (${this.read()}) { case ${this.read()}: L("same"); case 1: ${r.pick(["break;", ""])} default: L("d"); }`], [d > 0 ? 0.7 : 0, () => `try { ${this.statement(d - 1)} throw ${this.read()}; } catch (e) { L(S(e)); } finally { L(${this.read()}); }`],
      [this.others ? 0.4 : 0, () => `for (${r.pick(["arguments.length", "arguments[0]", "[arguments.length]", "p"])} of [[1], [2]]) L(p);`], [this.others ? 0.2 : 0, () => r.pick(["var arguments;", "var arguments = { length: 9 };", "{ let arguments = [1, 2, 3]; L(arguments.length); }", "{ function arguments() {} }"])],
    ])();
  }

  params() { return this.r.pick(["p, q", "p, q", "p, q", "p, q = arguments.length", "p = arguments.length?.toFixed(), q", "p, [q] = [arguments.length]", "p, ...q", "p, q, p2, p3"]); }
  args() { return this.r.list(this.r.int(5), (_, i) => this.r.pick(["1", "'a'", "undefined", "null", `[${i}]`])).join(", "); }

  fn(d) {
    const r = this.r, was = this.yields, params = this.params(), strict = !this.others && /^p, q$/.test(params) && r.chance(0.2), star = r.chance(0.15);
    this.level++;
    this.yields = star;
    const body = `${strict ? "'use strict'; " : ""}${r.list(r.range(1, 4), () => this.statement(d)).join(" ")} return ${this.expr(1)};`;
    this.yields = was;
    this.level--;
    return star ? `(...a) => { let g = (function* (${params}) { ${body} })(...a), s, o = []; for (let i = 0; i < 9 && !(s = g.next(i)).done; i++) o.push(s.value); return [o, s.value]; }` : `function (${params}) { ${body} }`;
  }
}

export function counted(r) {
  const out = ["var LOG = [];", "function L(v) { LOG.push(S(v)); return v; }", "function T2(f) { try { return f(); } catch (e) { return e.name; } }"];
  for (let i = 0; i < 12; i++) {
    const c = new Counted(r);
    out.push(`var f${i} = ${c.fn(2)};`, `for (var i = 0; i < ${r.pick([1, 3, 40])}; i++) { LOG = []; P(${i}, T(() => f${i}(${c.args()})), LOG.join()); }`, `LOG = []; P(${i}, T(() => new f${i}(${c.args()})), LOG.join());`);
  }
  return out.join("\n");
}
