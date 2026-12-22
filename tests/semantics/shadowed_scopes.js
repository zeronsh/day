const attempt = (source) => { try { return String(Function(source)(7)); } catch (e) { return e.name; } };
for (const source of [
  "return (function (b = () => { let b = 1; return b; }) { return b(); })()",
  "return (function (b, c = function () { const b = 2; return b; }) { return c(); })()",
  "return (function ({ b = function () { class b {} return b.name; } } = {}) { return b(); })()",
  "return ({ m(b = function () { let b = 3; return b; }) { return b(); } }).m()",
  "try { throw {}; } catch ({ a, b = () => { let a = 4; return a; } }) { return b(); }",
  "return function (a = 1) { let a; }",
  "try { throw {}; } catch ({ a }) { let a; }",
  "return (function arguments(a = 0) { var arguments; return arguments.length; })(1, 2)",
  "return (function arguments(a = 0) { var arguments = 5; return arguments; })(1, 2)",
]) console.log(attempt(source));
for (const text of ["var x = 5", "for (var x of [5]);", "for (var x in { p: 1 });", "var { x } = { x: 5 }", "{ let y; var [x = 5] = []; }", "try { throw 1; } catch { var x = 5; }"]) {
  console.log(attempt(`var x = 1; try { throw 0; } catch (x) { eval(${JSON.stringify(text)}); var seen = x; } return [seen, x];`),
    attempt(`var x = 1; const o = { x: 0 }; with (o) { eval(${JSON.stringify(text)}); } return [o.x, x];`),
    attempt(`const o = { x: 0 }; with (o) { eval(${JSON.stringify(text)}); } return [o.x, x];`));
}
console.log(attempt("var x = 1; const o = { x: 0 }; with (o) { eval('{ function x() {} }'); } return [o.x, typeof x];"));
var g = 1;
const holder = { g: 0 };
with (holder) { eval("var g = 2;"); }
try { throw 0; } catch (g) { eval("var g = 3;"); console.log(g); }
console.log(g, holder.g);
