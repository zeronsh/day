class Node {
  constructor(key, value) {
    this.key = key;
    this.value = value;
    this.left = null;
    this.right = null;
  }
}

class SplayTree {
  constructor() {
    this.root = null;
  }
  splay(key) {
    if (this.root === null) return;
    const pivot = new Node(null, null);
    let left = pivot, right = pivot, current = this.root;
    while (true) {
      if (key < current.key) {
        if (current.left === null) break;
        if (key < current.left.key) {
          const t = current.left;
          current.left = t.right;
          t.right = current;
          current = t;
          if (current.left === null) break;
        }
        right.left = current;
        right = current;
        current = current.left;
      } else if (key > current.key) {
        if (current.right === null) break;
        if (key > current.right.key) {
          const t = current.right;
          current.right = t.left;
          t.left = current;
          current = t;
          if (current.right === null) break;
        }
        left.right = current;
        left = current;
        current = current.right;
      } else break;
    }
    left.right = current.left;
    right.left = current.right;
    current.left = pivot.right;
    current.right = pivot.left;
    this.root = current;
  }
  insert(key, value) {
    if (this.root === null) {
      this.root = new Node(key, value);
      return;
    }
    this.splay(key);
    if (this.root.key === key) return;
    const node = new Node(key, value);
    if (key > this.root.key) {
      node.left = this.root;
      node.right = this.root.right;
      this.root.right = null;
    } else {
      node.right = this.root;
      node.left = this.root.left;
      this.root.left = null;
    }
    this.root = node;
  }
  remove(key) {
    this.splay(key);
    const removed = this.root;
    if (removed.key !== key) throw new Error("missing key");
    if (removed.left === null) {
      this.root = removed.right;
    } else {
      const right = removed.right;
      this.root = removed.left;
      this.splay(key);
      this.root.right = right;
    }
    return removed;
  }
  floor(key) {
    this.splay(key);
    if (this.root.key <= key) return this.root;
    let n = this.root.left;
    if (n === null) return null;
    while (n.right !== null) n = n.right;
    return n;
  }
  forEach(visit) {
    const stack = [];
    let n = this.root;
    while (n !== null || stack.length > 0) {
      while (n !== null) {
        stack.push(n);
        n = n.left;
      }
      n = stack.pop();
      visit(n);
      n = n.right;
    }
  }
}

function payload(depth, tag) {
  if (depth === 0) return { array: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], string: "leaf " + tag };
  return { left: payload(depth - 1, tag), right: payload(depth - 1, tag) };
}

function main() {
  let seed = 49734321;
  const random = () => {
    seed = (Math.imul(seed, 1664525) + 1013904223) | 0;
    return (seed >>> 1) / 0x7fffffff;
  };
  const tree = new SplayTree();
  const fresh = () => {
    const key = random();
    tree.insert(key, payload(4, String(key)));
    return key;
  };
  for (let i = 0; i < 4000; i++) fresh();
  for (let i = 0; i < 15000; i++) {
    const key = fresh();
    const near = tree.floor(key - 1e-9);
    tree.remove(near === null ? key : near.key);
  }
  let count = 0, previous = -1, ordered = true;
  tree.forEach((n) => {
    count++;
    if (n.key <= previous) ordered = false;
    previous = n.key;
  });
  return ordered ? count : -1;
}

const expected = 4000;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
