const BigNumber = require("bignumber.js");

module.exports = function () {
  const B = BigNumber.clone({ DECIMAL_PLACES: 60, ROUNDING_MODE: 4 });
  let sum = new B(0), term = new B(1);
  for (let i = 1; i < 60; i++) { sum = sum.plus(term); term = term.div(i); }
  show("e", sum.toFixed(50));
  let a = new B(1), b = new B(1).div(new B(2).sqrt()), t = new B(0.25), p = new B(1);
  for (let i = 0; i < 6; i++) { const n = a.plus(b).div(2); b = a.times(b).sqrt(); t = t.minus(p.times(a.minus(n).pow(2))); a = n; p = p.times(2); }
  show("pi", a.plus(b).pow(2).div(t.times(4)).toFixed(55));
  let f = new BigNumber(1);
  for (let i = 1; i <= 500; i++) f = f.times(i);
  show("factorial", f.toFixed());
  show("hash", new BigNumber(3).pow(2000).mod("1000000007000000009").toString());
  let acc = new BigNumber(0);
  for (let i = 1; i < 30000; i++) acc = acc.plus(new BigNumber(i).div(7).decimalPlaces(5)).times(1.0001).decimalPlaces(8);
  show("acc", acc.toString());
  show("formats", ["1234567.891", "-0", "1e-9", "1e30", "NaN", "-Infinity", "0xff", "0b101"].map((s) => { const n = new BigNumber(s); return [n.toFormat(2), n.toString(), n.toExponential(3), n.toPrecision(5), n.toString(16), n.isInteger(), n.integerValue().toString(), n.isFinite() ? n.toFraction().join("/") : null]; }));
  show("modes", [0, 1, 2, 3, 4, 5, 6, 7, 8].map((m) => ["2.5", "-2.5", "3.5", "2.51"].map((v) => new BigNumber(v).toFixed(0, m))));
  show("compare", [new BigNumber(0.1).plus(0.2).eq(0.3), new BigNumber("9007199254740993").gt("9007199254740992"), BigNumber.max(1, "3", 2).toString(), new BigNumber("zz", 36).toString(), new BigNumber(255).toString(36), JSON.stringify({ n: new BigNumber("1.10") })]);
};
