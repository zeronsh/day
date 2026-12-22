class Heap {
  constructor(less) {
    this.items = [];
    this.less = less;
  }
  get size() {
    return this.items.length;
  }
  push(item) {
    const { items, less } = this;
    let i = items.length;
    items.push(item);
    while (i > 0) {
      const parent = (i - 1) >> 1;
      if (!less(item, items[parent])) break;
      items[i] = items[parent];
      i = parent;
    }
    items[i] = item;
  }
  pop() {
    const { items, less } = this;
    const top = items[0];
    const last = items.pop();
    const n = items.length;
    if (n === 0) return top;
    let i = 0;
    for (;;) {
      let child = 2 * i + 1;
      if (child >= n) break;
      if (child + 1 < n && less(items[child + 1], items[child])) child++;
      if (!less(items[child], last)) break;
      items[i] = items[child];
      i = child;
    }
    items[i] = last;
    return top;
  }
}

class Graph {
  constructor(size) {
    this.edges = Array.from({ length: size }, () => []);
  }
  connect(from, to, weight) {
    this.edges[from].push({ to, weight });
    this.edges[to].push({ to: from, weight });
  }
  distances(source) {
    const best = new Array(this.edges.length).fill(Infinity);
    const queue = new Heap((a, b) => a.cost < b.cost);
    best[source] = 0;
    queue.push({ node: source, cost: 0 });
    while (queue.size > 0) {
      const { node, cost } = queue.pop();
      if (cost > best[node]) continue;
      for (const { to, weight } of this.edges[node]) {
        const next = cost + weight;
        if (next < best[to]) {
          best[to] = next;
          queue.push({ node: to, cost: next });
        }
      }
    }
    return best;
  }
}

function main() {
  const side = 60;
  const graph = new Graph(side * side);
  let seed = 99;
  const weight = () => {
    seed = (Math.imul(seed, 69069) + 1) & 0x7fffffff;
    return 1 + ((seed >> 7) % 20);
  };
  for (let y = 0; y < side; y++) {
    for (let x = 0; x < side; x++) {
      const at = y * side + x;
      if (x + 1 < side) graph.connect(at, at + 1, weight());
      if (y + 1 < side) graph.connect(at, at + side, weight());
    }
  }
  let sum = 0;
  for (let i = 0; i < 40; i++) {
    const d = graph.distances((i * 331) % (side * side));
    for (const v of d) sum += v;
  }
  return sum;
}

const expected = 36959401;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
