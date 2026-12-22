const show = x => Object.is(x, -0) ? "-0" : String(x);
const edge = [0, -0, 1, -1, 0.5, -0.5, 1.5, -1.5, 2.5, -2.5, 0.49999999999999994, -0.49999999999999994, 4503599627370495.5,
  4503599627370497, -4503599627370495.5, 9007199254740991, 2147483647, -2147483648, 4294967295, 4294967296, 1e21, 5e-324, 1.7976931348623157e308,
  Infinity, -Infinity, NaN, 65504, 65519.99999999999, 65520, 5.960464477539063e-8, 2.9802322387695312e-8, 2.980232238769532e-8, 1.1, 16777217, 1.401298464324817e-45, 0.0999755859375];
for (const f of ["abs", "ceil", "floor", "round", "trunc", "sign", "sqrt", "fround", "clz32"]) console.log(f, edge.map(x => show(Math[f](x))).join(" "));
if (Math.f16round) console.log(edge.map(x => show(Math.f16round(x))).join(" "));
for (const f of ["max", "min", "imul", "pow", "atan2", "hypot"]) {
  const row = [];
  const few = [0, -0, 1, -1, 0.5, 3, -3, 2147483647, Infinity, -Infinity, NaN];
  for (const a of few) for (const b of few) row.push(f == "atan2" || f == "pow" || f == "hypot" ? show(+Math[f](a, b).toPrecision(12)) : show(Math[f](a, b)));
  console.log(f, row.join(" "));
}
console.log(show(Math.max()), show(Math.min()), show(Math.hypot()), show(Math.hypot(-0)), show(Math.hypot(-3)), show(Math.max(1, 2, "3", 2.5)), show(Math.min(0, -0)), show(Math.max(-0, 0)));
console.log(Math.hypot(3, 4), Math.hypot(NaN, Infinity), Math.hypot(1, NaN), Math.hypot(3e200, 4e200), Math.hypot(3e-200, 4e-200), Math.hypot(2, 3, 6), Math.hypot("3", [4]));
for (const f of ["acos", "acosh", "asin", "asinh", "atan", "atanh", "cbrt", "cos", "cosh", "exp", "expm1", "log", "log10", "log1p", "log2", "sin", "sinh", "tan", "tanh"])
  console.log(f, [0, -0, 0.5, 1, -1, 2, 8, 1000, Infinity, -Infinity, NaN].map(x => show(+Math[f](x).toPrecision(12))).join(" "));
const order = [];
const probe = (n, v) => ({ valueOf() { order.push(n); return v; } });
Math.max(probe("a", NaN), probe("b", 1), probe("c", 2));
Math.hypot(probe("d", Infinity), probe("e", NaN));
Math.imul(probe("f", 3), probe("g", 4));
console.log(order.join(""));
for (const bad of [Symbol(), 1n]) for (const f of ["abs", "max", "hypot", "imul", "clz32", "round"]) try { Math[f](bad); console.log("no throw", f); } catch (e) { console.log(f, e.constructor.name); }
let lo = 1, hi = 0, sum = 0;
for (let i = 0; i < 20000; i++) { const r = Math.random(); lo = Math.min(lo, r); hi = Math.max(hi, r); sum += r; }
console.log(lo >= 0, hi < 1, lo < 0.01, hi > 0.99, Math.abs(sum / 20000 - 0.5) < 0.02);
console.log(Object.prototype.toString.call(Math), typeof Math, Math.max.length, Math.hypot.length, Math.atan2.length, Math.random.length, Math.abs.name);
console.log(["E", "LN10", "LN2", "LOG10E", "LOG2E", "PI", "SQRT1_2", "SQRT2"].map(k => k + "=" + Math[k] + JSON.stringify(Object.getOwnPropertyDescriptor(Math, k))).join("\n"));
