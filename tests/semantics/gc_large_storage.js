const report = [];
const junk = () => { let last; for (let i = 0; i < 300; i++) last = { i, s: "j" + i, a: [i] }; return last; };
const sum = (values) => { let total = 0; for (const value of values) total += value.id; return total; };

const list = [];
for (let i = 0; i < 5000; i++) list.push({ id: i });
for (let round = 0; round < 40; round++) {
  for (let i = round; i < list.length; i += 97) list[i] = { id: i + round };
  junk();
}
report.push(["array", list.length, sum(list)]);

for (let round = 0; round < 40; round++) {
  list.unshift({ id: round });
  list.splice(round * 100, 3, { id: 1 }, { id: 2 });
  list.push(list.shift());
  if (round % 8 === 0) list.reverse();
  if (round % 10 === 0) list.copyWithin(50, 3000, 3100);
  junk();
}
report.push(["moved", list.length, sum(list)]);

list.sort((a, b) => { if ((a.id & 1023) === 0) junk(); return a.id - b.id; });
let ordered = true;
for (let i = 1; i < list.length; i++) if (list[i - 1].id > list[i].id) ordered = false;
report.push(["sorted", ordered, sum(list)]);

for (let round = 0; round < 6; round++) {
  const source = Array.from({ length: 700 }, (_, i) => ({ id: (i * 7919 + round) % 700, tail: [{ id: i }] }));
  source.sort((a, b) => { source.length = 0; const pair = [a.id, b.id]; return pair[0] - pair[1]; });
  let wrong = 0;
  for (let i = 0; i < source.length; i++) if (source[i].id !== i || source[i].tail[0].id === undefined) wrong++;
  report.push(["emptied", source.length, wrong]);
}

for (let round = 0; round < 6; round++) {
  const names = [];
  for (let i = 0; i < 2600; i++) names.push("name " + round + " " + i);
  names.reverse();
  junk();
  names.unshift("first " + round);
  names.copyWithin(1500, 10, 200);
  junk();
  let wrong = 0;
  for (let i = 1; i < 1500; i++) if (names[i] !== "name " + round + " " + (2600 - i)) wrong++;
  report.push(["names", names.length, wrong]);
}

const indexed = Object.assign(new Map([[{ id: 1 }, { id: 2 }]]), Array.from({ length: 1200 }, (_, i) => ({ id: i })));
for (let i = 1200; i < 2400; i++) { indexed[i] = { id: i }; if (i % 100 === 0) junk(); }
report.push(["indexed", sum(Object.values(indexed)), sum(indexed.keys())]);

const map = new Map(), set = new Set();
for (let i = 0; i < 4000; i++) { map.set({ id: i }, { id: i * 2 }); set.add({ id: i }); }
let at = 0;
for (const key of map.keys()) { if (at++ % 53 === 0) { map.set(key, { id: at }); junk(); } }
at = 0;
for (const key of [...set]) if (at++ % 3 === 0) { set.delete(key); set.add({ id: key.id + 1 }); }
report.push(["map", map.size, sum(map.keys()), sum(map.values())]);
report.push(["set", set.size, sum(set)]);

const table = {};
for (let i = 0; i < 4000; i++) table["key" + i] = { id: i };
for (let i = 0; i < 4000; i += 41) { delete table["key" + i]; table["new" + i] = { id: i + 1 }; if (i % 5 === 0) junk(); }
report.push(["table", Object.keys(table).length, sum(Object.values(table))]);

const sparse = [];
for (let i = 0; i < 2500; i++) sparse[i * 1000003] = { id: i };
for (let i = 0; i < 2500; i += 29) { sparse[i * 1000003] = { id: i + 7 }; junk(); }
report.push(["sparse", Object.keys(sparse).length, sum(Object.values(sparse))]);

const queue = [];
let taken = 0;
for (let i = 0; i < 12000; i++) { queue.push({ id: i }); if (i % 3) taken += queue.shift().id; }
report.push(["queue", queue.length, taken, sum(queue)]);

for (const line of report) console.log(line.join(" "));
