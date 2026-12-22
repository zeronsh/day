const Decimal = require("decimal.js");

module.exports = function () {
  Decimal.set({ precision: 40, rounding: 4 });
  const rate = new Decimal("0.0425").div(12), loan = new Decimal("250000");
  const growth = rate.plus(1).pow(360), payment = loan.times(rate).times(growth).div(growth.minus(1));
  let balance = loan, interest = new Decimal(0);
  for (let i = 0; i < 360; i++) { const due = balance.times(rate).toDecimalPlaces(2); interest = interest.plus(due); balance = balance.plus(due).minus(payment.toDecimalPlaces(2)); }
  show("loan", [payment.toFixed(2), interest.toString(), balance.toString()]);
  let sum = new Decimal(0);
  for (let i = 1; i <= 3000; i++) { const line = new Decimal(i).times("19.99").times(new Decimal(100 - (i % 30)).div(100)); sum = sum.plus(line.toDecimalPlaces(2)); if (sum.gt("5000000")) sum = sum.minus("5000000"); }
  show("invoice", sum.toFixed(2));
  let a = new Decimal(1), b = new Decimal(2).sqrt().pow(-1), t = new Decimal("0.25"), p = new Decimal(1);
  Decimal.set({ precision: 400 });
  a = new Decimal(1); b = new Decimal(1).div(new Decimal(2).sqrt());
  for (let i = 0; i < 9; i++) { const n = a.plus(b).div(2); b = a.times(b).sqrt(); t = t.minus(p.times(a.minus(n).pow(2))); a = n; p = p.times(2); }
  show("pi", a.plus(b).pow(2).div(t.times(4)).toString());
  Decimal.set({ precision: 50 });
  for (const f of ["exp", "ln", "sin", "cos", "atan", "tanh", "cbrt", "log10"]) { let s = new Decimal(0); for (let i = 1; i < 12; i++) s = s.plus(Decimal[f](new Decimal(i).div(7))); show(f, s.toString()); }
  let factorial = new Decimal(1);
  Decimal.set({ precision: 1000 });
  for (let i = 1; i <= 300; i++) factorial = factorial.times(i);
  show("factorial", factorial.toFixed());
};
