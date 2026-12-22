class LinkedLru {
  constructor(capacity) {
    this.capacity = capacity;
    this.map = new Map();
    this.head = { key: null, value: null, prev: null, next: null };
    this.tail = { key: null, value: null, prev: this.head, next: null };
    this.head.next = this.tail;
  }
  unlink(node) {
    node.prev.next = node.next;
    node.next.prev = node.prev;
  }
  pushFront(node) {
    node.next = this.head.next;
    node.prev = this.head;
    node.next.prev = node;
    this.head.next = node;
  }
  get(key) {
    const node = this.map.get(key);
    if (node === undefined) return undefined;
    this.unlink(node);
    this.pushFront(node);
    return node.value;
  }
  set(key, value) {
    let node = this.map.get(key);
    if (node !== undefined) {
      node.value = value;
      this.unlink(node);
    } else {
      node = { key, value, prev: null, next: null };
      this.map.set(key, node);
      if (this.map.size > this.capacity) {
        const last = this.tail.prev;
        this.unlink(last);
        this.map.delete(last.key);
      }
    }
    this.pushFront(node);
  }
}

class MapLru {
  constructor(capacity) {
    this.capacity = capacity;
    this.map = new Map();
  }
  get(key) {
    const value = this.map.get(key);
    if (value === undefined) return undefined;
    this.map.delete(key);
    this.map.set(key, value);
    return value;
  }
  set(key, value) {
    this.map.delete(key);
    this.map.set(key, value);
    if (this.map.size > this.capacity) this.map.delete(this.map.keys().next().value);
  }
}

function exercise(cache, count, makeKey) {
  let seed = 7, hits = 0;
  for (let i = 0; i < count; i++) {
    seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff;
    const spread = (seed >> 8) % 3000;
    const key = makeKey(spread % ((seed >> 20) % 7 === 0 ? 3000 : 700));
    if (cache.get(key) === undefined) cache.set(key, i + 1);
    else hits++;
  }
  return hits;
}

function main() {
  const names = Array.from({ length: 3000 }, (_, i) => "key:" + i);
  let hits = exercise(new LinkedLru(500), 200000, (k) => k);
  hits = hits * 3 + exercise(new LinkedLru(500), 200000, (k) => names[k]);
  return hits * 3 + exercise(new MapLru(500), 200000, (k) => k);
}

const expected = 1406314;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
