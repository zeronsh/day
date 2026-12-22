const math = require("mathjs/lib/browser/math.js");

module.exports = function () {
  const scope = { a: 3, b: [[1, 2], [3, 4]] };
  for (const e of ["2 + 3 * 4 ^ 2 / 8", "sqrt(-4) + 2i", "det(b) + a!", "inv(b)", "f(x, y) = x ^ y - a", "f(2, 5)", "12.7 cm to inch", "sin(45 deg) ^ 2", "b * b' + 1", "1:3:12", "a > 2 ? \"yes\" : \"no\"", "0.1 + 0.2", "fraction(1, 3) + fraction(1, 6)", "bignumber(1) / 3", "simplify(\"2x + 3x - x\")", "mean(1, 5, 9) + std([2, 4, 4, 5])", "b[1, :]", "5 mod 3 + gcd(12, 18) + lcm(4, 6)", "3 km / 2 h to m/s", "combinations(10, 3)", "x = 4; y = x + 1; [x, y]", "bin(10)", "100 celsius to fahrenheit"]) {
    let r;
    try { r = math.format(math.evaluate(e, scope), { precision: 12 }); } catch (x) { r = x.message; }
    show(e, r);
  }
  for (const e of ["1 +", "undefinedThing + 1", "[1, 2] * [1, 2, 3]", "3 cm + 2 kg", "f("]) try { show(e, math.evaluate(e)); } catch (x) { show(e, x.name + ": " + x.message); }
  show("derivative", ["x^3 + 2x", "sin(x^2) * e^x", "log(x) / x"].map((e) => math.derivative(e, "x").toString()));
  show("simplify", ["(x + 1)^2 - x^2", "x / x + 0 * y", "2 * 3 * x"].map((e) => math.simplify(e).toString()));
  show("tex", math.parse("sqrt(x / (y + 1)) ^ alpha").toTex());
  const n = 24, m = math.matrix(math.range(0, n).map((i) => math.range(0, n).map((j) => ((i * 7 + j * 3) % 11) + (i === j ? 20 : 0)).toArray()).toArray());
  show("matrix", [math.round(math.det(m), 0) / 1e25, math.round(math.multiply(m, math.inv(m)), 6).toArray()[3].slice(0, 5), math.trace(m), math.round(math.lusolve(m, math.ones(n, 1)), 8).toArray().slice(0, 3)]);
  show("eigs", math.round(math.eigs([[2, 1, 0], [1, 3, 1], [0, 1, 4]]).values, 9));
  show("big", math.create({ number: "BigNumber", precision: 64 }).evaluate("pi * sqrt(2)").toString());
  const code = math.compile("x ^ 2 + y * sin(x) - 1");
  let sum = 0;
  for (let i = 0; i < 4000; i++) sum += code.evaluate({ x: i / 100, y: 2 });
  show("compiled", sum.toFixed(6));
};
