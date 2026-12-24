class Lru {
  constructor(most) {
    this.most = most;
    this.map = new Map();
    this.head = { key: null, value: null, prev: null, next: null };
    this.tail = { key: null, value: null, prev: this.head, next: null };
    this.head.next = this.tail;
  }
  unlink(node) {
    node.prev.next = node.next;
    node.next.prev = node.prev;
  }
  front(node) {
    node.next = this.head.next;
    node.prev = this.head;
    node.next.prev = node;
    this.head.next = node;
  }
  get(key) {
    const node = this.map.get(key);
    if (node === undefined) return undefined;
    this.unlink(node);
    this.front(node);
    return node.value;
  }
  set(key, value) {
    const node = { key, value, prev: null, next: null };
    this.map.set(key, node);
    if (this.map.size > this.most) {
      const last = this.tail.prev;
      this.unlink(last);
      this.map.delete(last.key);
    }
    this.front(node);
  }
}
const cache = new Lru(500);
let seed = 7, hits = 0, most = 0;
for (let i = 0; i < 120000; i++) {
  seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff;
  const key = (seed >> 8) % 3000;
  if (cache.get(key) === undefined) cache.set(key, i);
  else hits++;
  if (i % 1000 === 0) most = Math.max(most, held());
}
print(hits, most < 1500000 ? "small" : "most " + most);
