class List {
  constructor() {
    this.head = null;
  }
  add(value) {
    this.head = { value, next: this.head };
    return this;
  }
  [Symbol.iterator]() {
    let node = this.head;
    return {
      next() {
        if (node === null) return { done: true, value: undefined };
        const value = node.value;
        node = node.next;
        return { done: false, value };
      },
    };
  }
}

function main() {
  const list = new List();
  for (let i = 0; i < 1000; i++) list.add(i);
  let sum = 0;
  for (let round = 0; round < 2500; round++) {
    for (const v of list) sum += v;
    const [a, b] = list;
    sum += a - b;
  }
  return sum + [...list].length;
}

const expected = 1248753500;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
