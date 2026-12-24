function wide(count, seed) {
  const o = {};
  for (let i = 0; i < count; i++) o["w" + seed + "_" + i] = { i };
  for (let i = 0; i < count; i += 7) delete o["w" + seed + "_" + i];
  o[Symbol("mark" + seed)] = [seed];
  return o;
}

function check(o, count, seed) {
  let n = 0;
  for (const key in o) {
    const i = +key.slice(key.indexOf("_") + 1);
    if (o[key].i !== i || i % 7 === 0) throw new Error("wrong value of " + key);
    n++;
  }
  if (n !== count - Math.ceil(count / 7)) throw new Error("keys lost: " + n);
  const [mark] = Object.getOwnPropertySymbols(o);
  if (mark.description !== "mark" + seed || o[mark][0] !== seed) throw new Error("symbol lost");
}

const held = [];
for (let turn = 0; turn < 24; turn++) {
  const count = [250, 257, 385, 1500][turn % 4];
  held[turn % 5] = [wide(count, turn), count, turn];
  const back = JSON.parse(JSON.stringify(held[turn % 5][0]));
  for (const [o, n, seed] of held) check(o, n, seed);
  if (Object.keys(back).length !== count - Math.ceil(count / 7)) throw new Error("copy differs");
}
