const ohm = require("ohm-js");

module.exports = function () {
  const g = ohm.grammar(`
    Arithmetic {
      Exp = AddExp
      AddExp = AddExp "+" MulExp -- plus
        | AddExp "-" MulExp -- minus
        | MulExp
      MulExp = MulExp "*" ExpExp -- times
        | MulExp "/" ExpExp -- divide
        | ExpExp
      ExpExp = PriExp "^" ExpExp -- power
        | PriExp
      PriExp = "(" Exp ")" -- paren
        | "-" PriExp -- neg
        | ident
        | number
      ident (an identifier) = letter alnum*
      number (a number) = digit* "." digit+ -- fract
        | digit+ -- whole
    }`);
  const vars = { pi: Math.PI, e: Math.E };
  const s = g.createSemantics().addOperation("eval", {
    AddExp_plus: (a, _, b) => a.eval() + b.eval(), AddExp_minus: (a, _, b) => a.eval() - b.eval(), MulExp_times: (a, _, b) => a.eval() * b.eval(), MulExp_divide: (a, _, b) => a.eval() / b.eval(),
    ExpExp_power: (a, _, b) => a.eval() ** b.eval(), PriExp_paren: (_l, e, _r) => e.eval(), PriExp_neg: (_, e) => -e.eval(), ident(_a, _b) { return vars[this.sourceString] ?? NaN; }, number(_) { return parseFloat(this.sourceString); },
  }).addAttribute("depth", { _iter: (...c) => c.length && Math.max(...c.map((x) => x.depth)), _nonterminal: (...c) => 1 + Math.max(0, ...c.map((x) => x.depth)), _terminal: () => 0 });
  const long = Array.from({ length: 250 }, (_, i) => `(${i} + pi) * -2.5 ^ 2 / e`).join(" - ");
  show("eval", ["1 + 2 * 3", "2 ^ 3 ^ 2", "(1 - 2) - 3 - 4", long].map((t) => s(g.match(t)).eval()));
  show("depth", s(g.match("((1)) + 2")).depth);
  for (const bad of ["1 +", "(2", "2 & 3", ""]) show("bad", [g.match(bad).message, g.match(bad).shortMessage]);
  const matcher = g.matcher();
  matcher.setInput("1+22*3");
  const seen = [s(matcher.match()).eval()];
  for (const [a, b, t] of [[2, 4, "7"], [0, 0, "9-"], [1, 2, "*(2+"]]) { matcher.replaceInputRange(a, b, t); seen.push([matcher.getInput(), matcher.match().succeeded()]); }
  show("incremental", seen);
  const child = ohm.grammar("Sub <: Arithmetic { PriExp += \"|\" Exp \"|\" -- abs\n }", { Arithmetic: g });
  show("extend", child.extendSemantics(s).extendOperation("eval", { PriExp_abs: (_a, e, _b) => Math.abs(e.eval()) })(child.match("|3 - 5| * 2")).eval());
  for (const bad of ["G { a = b }", "G { a = a \"x\" }", "G { a = \"\"* }", "G { a = | }", "H <: Nope {}"]) try { ohm.grammar(bad); show("grammar", "accepted"); } catch (e) { show("grammar", e.message); }
  show("trace", g.trace("1+2").toString());
};
