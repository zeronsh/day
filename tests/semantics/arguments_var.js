function show(...values) { console.log(values.map((v) => (typeof v === "object" ? "object:" + v.length : String(v))).join(" ")); }

function plain() { var before = arguments; var arguments; return arguments === before; }
function assigned(a) { var seen = typeof arguments; var arguments = 7; return seen + arguments; }
function captured() { var arguments; return (() => arguments.length)(); }
function mapped(a) { var arguments; arguments[0] = "changed"; return a; }
function separate(a = 1, read = () => arguments) { var arguments; var same = arguments === read(); arguments = 2; return same + " " + typeof read() + " " + arguments; }
function parameter(arguments) { var arguments; return arguments; }
function hoisted() { return typeof arguments; function arguments() {} }
function evaluated() { eval("var arguments"); return arguments.length; }
function overwritten() { eval("var arguments = 5"); return arguments; }
show(plain(1), assigned(1), captured(1, 2, 3), mapped("old"), separate(), parameter(9), hoisted(), evaluated(1, 2), overwritten());

const attempt = (f) => { try { return String(f()); } catch (e) { return e.name; } };
show(
  attempt((a = eval("var a = 42")) => a),
  attempt(function (a = eval("var a = 42")) { return a; }),
  attempt(function (a, b = eval("var a = 42")) { return a; }),
  attempt(function (a = eval("var arguments = 42")) { return a; }),
  attempt((a = eval("var arguments = 42")) => arguments),
  attempt(function (a = eval("var fresh = 42")) { return fresh; }),
  attempt(function (a = (() => eval("var a = 42; a"))()) { return a; }),
  attempt(function (a = 1) { eval("var a = 42"); return a; }),
);

const parent = { join(a, b) { return a + "-" + b; } };
const child = { __proto__: parent, run(v) { return super.join("run", v); }, computed(v) { return super["jo" + "in"]("computed", v); } };
show(child.run(1), child.computed(2));

class Base { constructor(target) { return target; } }
class Stamped extends Base {
  #secret() { return "secret"; }
  get #value() { return "value"; }
  static read(o) { return o.#secret() + " " + o.#value; }
}
const target = {};
new Stamped(target);
show(Stamped.read(target), attempt(() => new Stamped(target)), attempt(() => Stamped.read({})));
