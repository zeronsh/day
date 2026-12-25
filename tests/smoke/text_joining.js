const failures = [];
const units = text => Array.from({ length: text.length }, (_, i) => text.charCodeAt(i));
const plain = { narrow: "abcdefghijklmnopqrstuvwxyz0123456789é", wide: "жирный кот 中文 😀 rybu lovit y reki 0123" };
const cut = (kind, n) => plain[kind].repeat(Math.ceil(n / plain[kind].length)).slice(0, n);

const shapes = {
  flat: (kind, n) => [cut(kind, n)],
  slice: (kind, n) => [cut(kind, n + 70).slice(3, n + 3), units(cut(kind, n + 70)).slice(3, n + 3)],
  buffer: (kind, n) => {
    let text = cut(kind, 60);
    const first = text;
    for (let i = 60; i < Math.max(n, 63); i++) text += "x";
    return [text, units(first).concat(Array(Math.max(n, 63) - 60).fill(120))];
  },
  joined: (kind, n) => {
    const half = Math.max(n >> 1, 30);
    const [left, right] = [cut(kind, half), cut("narrow", half)];
    return [left + right, units(left).concat(units(right))];
  },
};
const sizes = [1, 7, 16, 17, 33, 48, 64, 90, 200, 300];
const spell = (name, text, want) => {
  const got = units(text);
  if (got.length !== want.length || got.some((unit, i) => unit !== want[i])) failures.push(name);
};
const ways = {
  plus: (a, b) => a + b,
  template: (a, b) => `${a}${b}`,
  append: (a, b) => { let all = a; all += b; return all; },
  list: (a, b) => [a, b].join(""),
};
const kinds = Object.keys(plain);

for (const way in ways)
  for (const left in shapes)
    for (const right in shapes)
      for (const a of kinds)
        for (const b of kinds)
          for (const n of sizes) {
            const [x, xs = units(x)] = shapes[left](a, n);
            const [y, ys = units(y)] = shapes[right](b, sizes[(sizes.indexOf(n) * 3 + 1) % sizes.length]);
            const all = ways[way](x, y);
            const name = `${way} ${left} ${a} ${n} with ${right} ${b}`;
            spell(name, all, xs.concat(ys));
            spell(`${name}, left after`, x, xs);
            spell(`${name}, right after`, y, ys);
          }

for (const way in ways)
  for (const shape in shapes)
    for (const kind of kinds)
      for (const n of sizes) {
        const [x, xs = units(x)] = shapes[shape](kind, n);
        spell(`${way} ${shape} ${kind} ${n} with itself`, ways[way](x, x), xs.concat(xs));
      }

for (const kind of kinds)
  for (const left in shapes)
    for (const n of sizes)
      for (const number of [0, 7, 42, -1, 255, 256, 12345, -2147483648]) {
        const [x, xs = units(x)] = shapes[left](kind, n);
        spell(`${left} ${kind} ${n} before ${number}`, x + number, xs.concat(units(String(number))));
        const [y, ys = units(y)] = shapes[left](kind, n);
        spell(`${left} ${kind} ${n} after ${number}`, number + y, units(String(number)).concat(ys));
      }

let grown = "", expected = [];
for (let i = 0; i < 400; i++) {
  const piece = shapes[["joined", "slice", "flat", "buffer"][i % 4]](kinds[(i >> 5) % 2], sizes[i % sizes.length])[0];
  grown += piece;
  expected = expected.concat(units(piece));
  if (i % 50 === 0) spell(`grown ${i}`, grown, expected);
}
spell("grown", grown, expected);

console.log(failures.length ? failures.slice(0, 20).join("\n") : "ok");
