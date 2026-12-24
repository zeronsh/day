const wide = [], small = [], maps = new Map(), kept = {};
for (let i = 0; i < 9000; i++) wide.push(i + 0.5);
for (let i = 0; i < 40; i++) small.push(i);
for (let i = 0; i < 3000; i++) maps.set(i, i);
let seed = 7, wrong = 0;
const next = n => (seed = (seed * 48271) % 2147483647) % n;
const place = [];
for (let round = 0; round < 60000; round++) {
  const at = next(9000);
  if (round % 7 === 0) {
    wide[at] = { round };
    place[at] = round;
    maps.set(at % 3000, [round]);
    small[at % 40] = { at: { round } };
  } else {
    wide[at] = round + 0.25;
    place[at] = -1;
    if (round % 3) maps.set(at % 3000, round); else small[at % 40] = round;
  }
  if (round % 1000 === 999) kept[round] = wide.slice(at, at + 20);
}
for (let i = 0; i < 9000; i++) {
  const held = wide[i];
  if (place[i] >= 0 ? held.round !== place[i] : typeof held !== "number") wrong++;
}
for (const [key, held] of maps) if (typeof held !== "number" && held[0] % 7) wrong++;
for (const held of small) if (typeof held !== "number" && held.at.round % 7) wrong++;
for (const name in kept) for (const held of kept[name]) if (typeof held !== "number" && held.round % 7) wrong++;
print("wrong", wrong);
