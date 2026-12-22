const Decimal = require("decimal.js");

module.exports = function () {
  Decimal.set({ precision: 60 });
  const d = (x) => new Decimal(x);
  show("pi", Decimal.acos(-1).toString());
  show("functions", ["exp", "ln", "sin", "cos", "tan", "atan", "sinh", "cbrt", "log2", "log10", "sqrt"].map((f) => f + "=" + Decimal[f]("1.2345678901234567890123")));
  show("arithmetic", [d(1).div(3), d("0.1").plus("0.2"), d("1e-30").minus(1), d(2).pow("0.5"), d(2).pow(300), d(-7).mod(3), d("123.456").toSD(4), d("1e21"), d("-0"), d("0xff.8"), d("0b101.1")].map(String));
  let e = d(0), f = d(1);
  for (let i = 1; i < 60; i++) { e = e.plus(f); f = f.div(i); }
  show("e", e.toFixed(50));
  let x = d(1);
  for (let i = 0; i < 300; i++) x = x.times("1.000123").plus(d(i).div(7)).sqrt();
  show("loop", x.toString());
  show("format", [d("1234.5678").toFixed(2), d("1234.5678").toExponential(3), d("0.00001234").toPrecision(2), d(255).toHex(), d("0.1").toBinary().slice(0, 40), d("3.14159").toFraction(100).map(String), d("5.5").round() + "", Decimal.round(-2.5) + ""]);
  show("special", [d(NaN), d(Infinity).minus(Infinity), d(1).div(0), d(-1).sqrt(), d(0).pow(0), Decimal.hypot(3, 4), Decimal.max(1, "7", 3), Decimal.atan2(1, -1).toSD(20)].map(String));
  for (const bad of ["abc", "1.2.3", {}, "0x"]) try { d(bad); } catch (err) { show("bad", err.message); }
  show("compare", [d("1.0").eq(1), d(2).gt("1.99999999999999999999999"), d(1).cmp(NaN), d("9".repeat(70)).toString()]);
};
