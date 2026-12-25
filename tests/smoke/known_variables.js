const seen = [], note = (...x) => seen.push(x.map(String).join(" "));
const tried = (f) => { try { return f(); } catch (e) { return e.name; } };
function plain() { var N = 5; let M = 7; const f = () => N + M; return [N, M, f(), N * M, -N, `${N}`]; }
function before() { const a = N; var N = 5; return [a, N]; }
function beforeCalled() { const a = g(); var N = 5; function g() { return N; } return [a, g()]; }
function handed(out) { out.g = g; const a = out.g(); var N = 5; function g() { return N; } return [a, out.g()]; }
function branch(x) { if (x) { var N = 5; } return N; }
function other(x) { if (x) var N = 5; else return [N]; return N; }
function loops() { const out = []; for (let i = 0; i < 3; i++) { out.push(N); var N = 5; } return out; }
function again() { var N = 5; var a = N; var N = 6; return [a, N]; }
function bare() { var N = 5; var N; return N; }
function twice(x) { var N = 5; if (x) { var N = 6; } return N; }
function written() { var N = 5; const f = () => { N = 9; }; const a = N; f(); return [a, N]; }
function writtenInner() { let N = 5; function f() { N++; } const a = N; f(); f(); return [a, N]; }
function writtenLater() { let N = 5; const f = () => N; const a = f(); N = 8; return [a, f()]; }
function pattern() { let N = 5; [N] = [6]; var M = 1; ({ M } = { M: 2 }); return [N, M]; }
function heads() { var N = 5; const out = []; for (N of [1, 2]) out.push(N); for (var M = 3; M < 5; M++) out.push(M); for (N in { a: 1 }) out.push(N); return [out, N, M]; }
function headLet() { const out = []; for (let i = 0, n = 3; i < n; i++) out.push(() => i + n); return out.map((f) => f()); }
function evals() { var N = 5; let M = 6; eval("N = 7; M = 8"); return [N, M]; }
function evalsInner() { var N = 5; return [(() => eval("N = 7"))(), N]; }
function evalsBefore() { eval("var K = 3"); var N = 5; const f = (s) => eval(s); f("N = 6"); return [N, K]; }
function evalShadows() { var N = 5; const f = (s) => { eval(s); return N; }; return [f("var N = 6"), f("1"), N]; }
function withs(o) { var N = 5; with (o) { N = 6; } return N; }
function withReads(o) { var N = 5; with (o) { return N; } }
function withDeclares(o) { with (o) { var N = 5; } return N; }
function params(N) { var N = 5; return [N, arguments[0]]; }
function paramsBare(N) { var N; return N; }
function argumentsVar() { var arguments = 5; return arguments; }
function functionVar() { var N = 5; function N() {} return N; }
function functionVarBare() { var N; function N() {} return typeof N; }
function catches() { var N = 1; try { throw 2; } catch (N) { var N = 5; note(N); } return N; }
function tries() { try { throw 1; var N = 5; } catch { return N; } }
function finals() { try { JSON.parse("{"); var N = 5; } catch { } finally { return N; } }
function labels(x) { out: { if (x) break out; var N = 5; } return N; }
function cases(x) { switch (x) { case 0: var N = 5; break; case 1: return [N]; } return N; }
function casesFall(x) { switch (x) { case 0: var N = 5; case 1: return N; } }
function casesLet(x) { switch (x) { case 0: let N = 5; case 1: return tried(() => N); } }
function continues() { const out = []; for (const i of [0, 1, 2]) { if (i == 0) continue; var N = 5; out.push(N); } out.push(N); return out; }
function whiles(n) { while (n--) { var N = 5; } return N; }
function doing() { do { var N = 5; } while (N != 5); return N; }
function conditional(x) { x && (() => { var N = 5; return N; })(); return typeof N; }
function* yields() { yield N; var N = 5; yield N; let M = 3; yield M; }
async function awaits() { const a = N; await null; var N = 5; await null; return [a, N]; }
function defaults(a = () => N) { var N = 5; return [tried(a), N]; }
function named() { var f = function N() { return typeof N; }; var N = 5; return [f(), N]; }
function classes() { let N = 5; class A { x = N; static y = N; [N]() { return N; } } return [new A().x, A.y, A.prototype[5]()]; }
function classWrites() { let N = 5; class A { static { N = 6; } } return N; }
function nested() { var N = 5; return (() => (() => { var M = N; return (() => M + N)(); })())(); }
function recursive(n) { var N = 5; const f = () => N; return n ? [f(), ...recursive(n - 1)] : [N]; }
function increments() { let a = 1, b = 1, c = 1, d = 1; a++; --b; c += 2; d ||= 3; let e = null; e ??= 4; return [a, b, c, d, e]; }
function objects() { var N = "key"; return [{ N }.N, { [N]: 1 }.key, ({ key: 2 })[N], N in { key: 1 }]; }
function deletes() { var N = 5; return [delete N, N, typeof N]; }
function voids() { var N = undefined, M = null; let K = void 0; return [N, M, K, N ?? 1, M ?? 2, typeof K]; }
function negative() { let Z = -0, N = -5, F = !1; return [1 / Z, N, Math.abs(N), F]; }
function comma() { var a = 1, b = a, c = b + 1; a = 10; return [a, b, c]; }
function chained() { var a, b; a = b = 5; return [a, b]; }
function tdz() { const f = () => N; const a = tried(f); let N = 5; return [a, f()]; }
function tdzLoop() { const out = [], fs = []; for (let i = 0; i < 2; i++) { fs.push(() => N); out.push(tried(fs[i])); let N = 5; out.push(fs[i]()); } return out; }
function strictArgs() { "use strict"; var N = 5; return [N, (function (N) { return N; })(6)]; }
var deep = (function () {
  "use strict";
  var SMALL = 1e-6, abs = Math.abs;
  function make() {
    var side = 90, far = 1;
    function lines() {
      const near = [1, 2, 3].filter(function (x) { const rest = x % side; return abs(rest) > SMALL && typeof rest === "number"; });
      return near.concat([90, 180, 270].filter(function (y) { const rest = y % side; return abs(rest) > SMALL * far && typeof rest === "number"; }));
    }
    lines.turn = function (x) { side = x; return lines; };
    return lines;
  }
  return () => [make()().length, make().turn(2)().length, SMALL];
})();
const calls = [deep, plain, before, beforeCalled, () => handed({}), () => branch(0), () => branch(1), () => other(0), () => other(1), loops, again, bare, () => twice(0), () => twice(1), written, writtenInner, writtenLater, pattern, heads, headLet, evals, evalsInner, evalsBefore, evalShadows, () => withs({}), () => withs({ N: 1 }), () => withReads({ N: 1 }), () => withReads({}), () => withDeclares({ N: 1 }), () => withDeclares({}), () => params(1), () => paramsBare(2), argumentsVar, functionVar, functionVarBare, catches, tries, finals, () => labels(0), () => labels(1), () => cases(0), () => cases(1), () => cases(2), () => casesFall(0), () => casesFall(1), () => casesLet(0), () => casesLet(1), continues, () => whiles(0), () => whiles(2), doing, () => conditional(1), () => [...yields()], defaults, named, classes, classWrites, nested, () => recursive(2), increments, objects, deletes, voids, negative, comma, chained, tdz, tdzLoop, strictArgs];
for (const f of calls) { const a = JSON.stringify(tried(f), (k, v) => v === undefined ? "undefined" : typeof v == "number" ? String(v) : v); note(f.name || String(f), a, a === JSON.stringify(tried(f), (k, v) => v === undefined ? "undefined" : typeof v == "number" ? String(v) : v)); }
awaits().then((x) => { note("awaits", x); console.log(seen.join("\n")); });
