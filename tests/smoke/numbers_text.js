const show = (...a) => console.log(a.map(String).join(" "));
show(0, -0, 1.5, 1e21, 1e20, 123456789012345680000, 1e-6, 1e-7, 5e-324, 1.7976931348623157e308, 0.1 + 0.2, 100, -1e-10, 4294967295, 2 ** 53);
show(Number(""), Number(" 12 "), Number("0x1f"), Number("0b11"), Number("0o17"), Number("-0x1"), Number("1e1000"), Number("-Infinity"), Number(".5"), Number("5."), Number("."), Number("1 2"), Number("\u00a07\ufeff"), Number("1_0"));
show((255).toString(16), (0.5).toString(2), (-255.5).toString(16), (1e21).toString(7).length, (0.1).toString(3), (2 ** 60).toString(32));
show(9007199254740993, 0.1e-5, 123e-20, 2.5e+25, 1 / 3, 100 / 3, 5e-7, 123456.789);
const o = {}; o[1.5] = 1; o["1.5"] = 2; o[-1] = 3; o["-1"] = 4; o[1e21] = 5; o["01"] = 6; o[1] = 7; o["4294967295"] = 8; o[4294967294] = 9;
show(JSON.stringify(Object.entries(o)));
let seed = 1, h = 0;
const next = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
for (let i = 0; i < 20000; i++) {
  const x = (next() - 0.5) * Number("1e" + Math.floor(next() * 60 - 30)), s = String(x);
  if (Number(s) !== x || +(s + "") !== x) show("round trip", x);
  for (let k = 0; k < s.length; k++) h = (h * 31 + s.charCodeAt(k)) | 0;
}
show(h);
show(1n + 2n + "", "5" * "2", "3" + 4, 3 + +"4", "10" / 4, "b" > "a", "10" < "9", 10 < "9", null + 1, undefined + 1, true + "x", [1, 2] + "", {} + "", 1n == "1", 2n > "1", "0x10" == 16n);
