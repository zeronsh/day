const bytes = MB * 1048576;
let seed = 1;
const random = (n) => {
  seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff;
  return ((seed >>> 8) * 128 + (seed & 127)) % n;
};
const make = {
  objects: { size: 72, item: (i) => ({ id: i, at: { x: i, y: -i } }) },
  linked: { size: 56, item: (i, all, n) => ({ id: i, next: all(random(n)), other: all(random(n)), value: i * 2 }) },
  strings: { size: 72, item: (i) => ["name " + i] },
  maps: { size: 400, item: (i) => new Map([["id", i], ["name", { i }], ["next", null]]) },
  closures: { size: 104, item: (i) => { let n = i; return () => n++; } },
  arrays: { size: 900, item: (i) => { const a = []; for (let j = 0; j < 100; j++) a.push(j % 10 ? j + i : { j }); return a; } },
};
const PAGE = 1024;

function paged({ size, item }) {
  const n = Math.max(PAGE, Math.floor(bytes / size));
  const pages = [];
  const all = (i) => { const page = pages[Math.floor(i / PAGE)]; return page === undefined ? null : page[i % PAGE] ?? null; };
  for (let i = 0; i < n; i++) {
    if (i % PAGE === 0) pages.push([]);
    pages[pages.length - 1].push(item(i, all, i + 1));
  }
  return { n, size, replace(i) { pages[Math.floor(i / PAGE)][i % PAGE] = item(i, all, n); }, count: () => pages.length };
}

function table() {
  const n = Math.max(PAGE, Math.floor(bytes / 40));
  const rows = [];
  for (let i = 0; i < n; i++) rows.push({ id: i, x: i });
  return { n, size: 40, replace(i) { rows[i] = { id: i, x: -i }; }, count: () => rows.length };
}

function bigmap() {
  const n = Math.max(PAGE, Math.floor(bytes / 72));
  const rows = new Map();
  for (let i = 0; i < n; i++) rows.set(i, { id: i, x: i });
  return { n, size: 72, replace(i) { rows.set(i, { id: i, x: -i }); }, count: () => rows.size };
}

const started = Date.now();
const heap = KIND === "table" ? table() : KIND === "bigmap" ? bigmap() : paged(make[KIND]);
const built = Date.now();
const total = Math.max(30 * 1048576, bytes * 2);
let sum = 0;
for (let spent = 0, i = 0; spent < total; i++) {
  heap.replace(random(heap.n));
  for (let j = 0; j < 4; j++) sum += { a: i, b: [j, i] }.b[1];
  spent += heap.size + 4 * 72;
}
print("ms " + (built - started) + " " + (Date.now() - built) + " " + heap.count() + " " + sum);
