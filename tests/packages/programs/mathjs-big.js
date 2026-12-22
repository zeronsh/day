const math = require("mathjs/lib/browser/math.js");

module.exports = function () {
  const n = 40, m = math.matrix(Array.from({ length: n }, (_, i) => Array.from({ length: n }, (_, j) => ((i * 7 + j * 3) % 11) + (i === j ? 20 : 0))));
  let x = m;
  for (let i = 0; i < 3; i++) x = math.multiply(x, math.inv(math.add(x, m)));
  show("matrix", math.round(math.trace(x), 8));
  const code = math.parse("sqrt(x ^ 2 + y ^ 2) * sin(x / (y + 1)) + max(x, y, 3) - abs(x - y) / 2").compile();
  let sum = 0;
  for (let i = 0; i < 6000; i++) sum += code.evaluate({ x: i / 100, y: i % 17 });
  show("compiled", sum.toFixed(6));
  const forms = ["2x + 3x - x * 4 + y", "(x + 1) * (x - 1) + x ^ 2", "x / x + 0 * y + sin(0)", "3 * (x + 2) - 2 * (x - 5)"];
  for (let i = 0; i < 6; i++) show("simplify", forms.map((f) => math.simplify(f.replace("3", i + 3)).toString()));
  show("derivative", ["x^3 * sin(x)", "e^(x^2) / x", "log(x) * tan(x)"].map((f) => math.derivative(f, "x").toString()));
  let length = math.unit(0, "m");
  for (let i = 0; i < 600; i++) length = math.add(length, math.unit(i, i % 2 ? "cm" : "inch"));
  show("units", math.format(length, 10));
  let z = math.complex(0, 0), c = math.complex(-0.4, 0.6), f = math.fraction(0);
  for (let i = 0; i < 4000; i++) z = math.add(math.multiply(z, z), c);
  for (let i = 1; i < 30; i++) f = math.add(f, math.fraction(1, i));
  show("numbers", [math.format(z, 8), math.format(f)]);
};
