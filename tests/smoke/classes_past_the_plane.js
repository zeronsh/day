const hex = (c) => "\\u{" + c.toString(16) + "}";
const pages = Array.from({ length: 30 }, (_, i) => hex(300 + i * 700) + "-" + hex(340 + i * 700)).join("");
const lone = Array.from({ length: 4 }, (_, i) => hex(400 + i * 90)).join("");
function ranges(count, first, gap, width) {
  const all = [];
  for (let i = 0; i < count; i++) all.push([first + i * gap, first + i * gap + width]);
  return all;
}
let wrong = 0, seen = 0;
for (const near of ["", "a-f", lone, pages]) {
  for (let count = 1; count <= 40; count += count < 12 ? 1 : 7) {
    for (const [first, gap, width] of [[0x10000, 5, 0], [0x1f0a1, 16, 3], [0x10ffff - (count - 1) * 9, 9, 0], [0x1fffe, 1024, 1000]]) {
      const set = ranges(count, first, gap, width);
      const text = near + set.map(([a, b]) => a === b ? hex(a) : hex(a) + "-" + hex(b)).join("");
      const one = new RegExp("^[" + text + "]$", "u"), none = new RegExp("^[^" + text + "]$", "u"), run = new RegExp("^[" + text + "]{2,}$", "u");
      for (const [a, b] of set) {
        for (const c of [a - 1, a, b, b + 1]) {
          if (c < 0x10000 || c > 0x10ffff) continue;
          const inside = set.some(([low, high]) => low <= c && c <= high), s = String.fromCodePoint(c);
          seen++;
          if (one.test(s) !== inside || none.test(s) === inside || run.test(s + s + s) !== inside) wrong++;
        }
      }
    }
  }
}
print(seen, wrong);
print("🂡🂢🂣🂤🂥".match(/([\u{1f0a1}-\u{1f0ae}]{5})|([\u{1f0b1}-\u{1f0be}]{5})/u).map(String).join());
