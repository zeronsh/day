let n = 0;
for (let round = 0; round < 6; round++) {
  const rows = [];
  for (let i = 0; i < 260; i++) { const o = {}; for (let k = 0; k <= i % 9; k++) o["key" + (i * 3 + k) + "_" + round] = [i, { a: k }]; o.tail = { x: i, ["y" + i % 40]: null }; rows.push(o); }
  const text = JSON.stringify(rows);
  for (let j = 0; j < 4; j++) { const back = JSON.parse(text); n += back.length; if (JSON.stringify(back) !== text) console.log("BAD", round, j); }
}
console.log(n);
