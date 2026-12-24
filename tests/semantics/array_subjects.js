let digest = 7, noted = 0;
function note(...xs) { const s = xs.join(" "); for (let i = 0; i < s.length; i++) digest = (digest * 31 + s.charCodeAt(i)) % 1000000007; if (++noted % 16 === 0) { console.log(noted, digest); digest = 7; } }
function has(a, i) { if (a[i] !== undefined) return true; var yes = false, b = a.slice(i, i + 1); b.forEach(function () { yes = true; }); return yes; }
function show(v, d) {
  d = d || 0;
  if (v === null) return "null";
  if (typeof v === "string") return '"' + v + '"';
  if (typeof v === "function") return "fn";
  if (typeof v === "object") {
    if (d > 3) return "...";
    if (Array.isArray(v)) {
      var s = "[" + v.length + ":";
      for (var i = 0; i < v.length && i < 40; i++) s += (has(v, i) ? show(v[i], d + 1) : "_") + ",";
      return s + "]";
    }
    if (v.message !== undefined) return "E: " + v.message;
    var s = "{";
    for (var k = 0; k < 9; k++) if (v[k] !== undefined) s += k + "=" + show(v[k], d + 1) + ","; s += "L" + v.length;
    return s + "}";
  }
  if (v === 0 && 1 / v < 0) return "-0";
  return "" + v;
}
var n = 0;
function t(f) { n++; var r; try { r = show(f()); } catch (e) { r = "threw " + show(e); } note(n + " " + r); }
var P = Array.prototype;
function like() { var o = { length: 5 }; o[0] = "a"; o[2] = "c"; o[4] = "e"; return o; }
var subjects = [
  function () { return []; }, function () { return [1]; }, function () { return [3, 1, 2]; },
  function () { return [1, , 3, , 5]; }, function () { return [NaN, -0, 0, undefined, null, "x", 1.5]; },
  function () { return like(); }, function () { return "hello"; }, function () { var a = [1, 2, 3]; a[5000] = 9; a[90000] = 7; return a; },
  function () { var a = []; for (var i = 0; i < 40; i++) a[i] = (i * 7919) % 41; return a; },
  function () { return [[1, [2, [3, [4]]]], [], [5]]; }, function () { return new Array(6); }, function () { return new Array(600); },
  function () { return Object.freeze ? Object.freeze([1, 2, 3]) : [1, 2, 3]; },
  function () { return null; }, function () { return 5; }, function () { return { length: -1 }; },
  function () { var o = { length: "3" }; o[0] = 1; o[1] = 2; o[2] = 3; o[3] = 4; return o; },
];
var calls = [
  ["at", [[0], [-1], [1.7], [NaN], [100], ["1"]]], ["concat", [[], [1, [2, 3], [[4]]], [like()], [[, 1]]]],
  ["copyWithin", [[0, 1], [1, 0], [0, 2, 3], [-2, 0], [2, 0, 3]]], ["fill", [[7], [7, 1], [7, 1, 2], [7, -2], [7, 3, 1]]],
  ["lastIndexOf", [[1], [3], [NaN], [undefined], ["c"], [3, -2], [0], ["l"], [1, 0]]], ["pop", [[]]], ["push", [[], [1], [1, 2, 3, 4, 5, 6]]],
  ["reverse", [[]]], ["shift", [[]]], ["unshift", [[], [0], [7, 8, 9]]], ["slice", [[], [1], [1, 3], [-2], [0, -1], [2, 1]]],
  ["sort", [[], [function (a, b) { return a - b; }], [function (a, b) { return b - a; }], [function (a, b) { return a < b ? 1 : a > b ? -1 : 0; }], [5]]],
  ["splice", [[], [1], [0, 1], [1, 0, "n"], [1, 2, "n", "m", "o"], [-1, 1], [1, 1, 5]]],
  ["includes", [[1], [NaN], [undefined], ["c"], [0], [3, 1], ["l"]]], ["indexOf", [[1], [NaN], [undefined], ["c"], [0], [3, 1], [3, -1], ["l"]]],
  ["join", [[], ["-"], [""], ["ab"], ["é"], ["☃"]]], ["flat", [[], [0], [Infinity], [2]]],
  ["toReversed", [[]]], ["toSorted", [[], [function (a, b) { return b - a; }]]], ["toSpliced", [[], [1], [1, 1], [1, 0, "x", "y"]]], ["with", [[0, "w"], [-1, "w"], [10, 1]]],
  ["toString", [[]]],
  ["forEach", [[f3], [], [5]]], ["map", [[f3], [function (x) { return x + "s"; }]]], ["filter", [[f3], [function (x) { return x > 1; }]]], ["some", [[f3], [function (x) { return x > 4; }]]],
  ["every", [[f3], [function (x) { return x < 4; }]]], ["find", [[function (x) { return x > 1; }], [f3]]], ["findIndex", [[function (x) { return x > 1; }], [f3]]],
  ["findLast", [[function (x) { return x > 1; }], [f3]]], ["findLastIndex", [[function (x) { return x > 1; }], [f3]]],
  ["reduce", [[function (a, b, i) { return "" + a + b + i; }], [function (a, b, i) { return "" + a + b + i; }, "s"], [5]]],
  ["reduceRight", [[function (a, b, i) { return "" + a + b + i; }], [function (a, b, i) { return "" + a + b + i; }, "s"]]],
  ["flatMap", [[function (x) { return [x, [x]]; }], [f3]]],
];
var log = "";
function f3(x, i, a) { if (log.length < 300) log += show(x, 2) + i + (a === cur) + (this === undefined ? "" : "T") + ";"; }
var cur;
for (var c = 0; c < calls.length; c++) for (var s = 0; s < subjects.length; s++) for (var a = 0; a < calls[c][1].length; a++) {
  log = "";
  try { cur = subjects[s](); } catch (e) { cur = null; }
  var name = calls[c][0], args = calls[c][1][a], r, o = cur;
  if (o === null || typeof o !== "object") { if (o === null) continue; }
  var f = P[name];
  try {
    if (typeof o === "object") { if (!Array.isArray(o)) o[name] = f; r = args.length == 0 ? o[name]() : args.length == 1 ? o[name](args[0]) : args.length == 2 ? o[name](args[0], args[1]) : args.length == 3 ? o[name](args[0], args[1], args[2]) : args.length == 5 ? o[name](args[0], args[1], args[2], args[3], args[4]) : o[name](1, 2, 3, 4, 5, 6);  }
    else { if (o === 5) { Number.prototype[name] = f; } else { if (!(name === "at" || name === "concat" || name === "slice" || name === "includes" || name === "indexOf" || name === "lastIndexOf" || name === "toString")) String.prototype[name] = f; } r = args.length < 2 ? o[name](args[0]) : args.length == 2 ? o[name](args[0], args[1]) : o[name](args[0], args[1], args[2], args[3], args[4]); }
    r = show(r);
  } catch (e) { r = "threw " + show(e); }
  note(name + s + "/" + a + " " + r + " | " + show(cur) + (log ? " | " + log : ""));
}
console.log(noted, digest);
