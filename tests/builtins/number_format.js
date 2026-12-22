const values = [0, -0, 0.5, 1.5, 2.5, 1.005, 1.45, 9.995, 99.5, 999.9999, 123.456, 1e-7, 1.5e-10, 5e-324, 2 ** 53, 1e20, 1e21, 123456789012345680000, 1.7976931348623157e308, 0.1 + 0.2, Infinity, NaN];
for (const x of values.flatMap((v) => [v, -v])) {
  console.log([0, 1, 2, 10, 20, 25, 100].map((d) => x.toFixed(d)).join(" "));
  console.log([undefined, 0, 1, 3, 17, 40, 100].map((d) => x.toExponential(d)).join(" "));
  console.log([undefined, 1, 2, 6, 17, 21, 100].map((d) => x.toPrecision(d)).join(" "));
}
for (const s of ["12px", "0x1F", " -42", "+7", "", "-", "0b1", "9007199254740993", "123456789012345678901234567890", "1e3", "\u20287", "zz"]) {
  console.log(JSON.stringify(s), [undefined, 0, 1, 2, 8, 10, 16, 37].map((r) => parseInt(s, r)).join(" "), parseFloat(s));
}
console.log([-0.5, 0, -0, 1e21, 1e-7, 123.9, -123.9].map((x) => Object.is(parseInt(x), -0) ? "-0" : parseInt(x)).join(" "));
for (const f of [() => (1).toFixed(101), () => (1).toPrecision(0), () => (1).toExponential(-1), () => (1).toString(37)]) {
  try { f(); console.log("no error"); } catch (e) { console.log(e.name); }
}
console.log(parseInt("zz", 36), parseInt("-Kona", 36));
console.log(parseFloat === Number.parseFloat, parseInt === Number.parseInt, Number(12n ** 30n), Number.isInteger(5e-324), Number.isSafeInteger(2 ** 53));
