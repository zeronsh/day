var seed = 49734321;
function random() { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed / 0x7fffffff; }
function payload(depth, tag) {
  if (depth === 0) return { array: [0, 1, 2, 3, 4, 5, 6, 7, 8, 9], string: "String for key " + tag + " in leaf node" };
  return { left: payload(depth - 1, tag), right: payload(depth - 1, tag) };
}
function Node(key, value) { this.key = key; this.value = value; this.left = null; this.right = null; }
function Splay() { this.root = null; }
Splay.prototype.splay = function (key) {
  if (this.root === null) return;
  var dummy = new Node(null, null), left = dummy, right = dummy, current = this.root, tmp;
  while (true) {
    if (key < current.key) {
      if (current.left === null) break;
      if (key < current.left.key) { tmp = current.left; current.left = tmp.right; tmp.right = current; current = tmp; if (current.left === null) break; }
      right.left = current; right = current; current = current.left;
    } else if (key > current.key) {
      if (current.right === null) break;
      if (key > current.right.key) { tmp = current.right; current.right = tmp.left; tmp.left = current; current = tmp; if (current.right === null) break; }
      left.right = current; left = current; current = current.right;
    } else break;
  }
  left.right = current.left; right.left = current.right; current.left = dummy.right; current.right = dummy.left; this.root = current;
};
Splay.prototype.insert = function (key, value) {
  if (this.root === null) { this.root = new Node(key, value); return; }
  this.splay(key);
  if (this.root.key === key) return;
  var node = new Node(key, value);
  if (key > this.root.key) { node.left = this.root; node.right = this.root.right; this.root.right = null; }
  else { node.right = this.root; node.left = this.root.left; this.root.left = null; }
  this.root = node;
};
Splay.prototype.remove = function (key) {
  this.splay(key);
  if (this.root.key !== key) return null;
  var removed = this.root;
  if (this.root.left === null) this.root = this.root.right;
  else { var right = this.root.right; this.root = this.root.left; this.splay(key); this.root.right = right; }
  return removed;
};
Splay.prototype.greatest = function (key) {
  this.splay(key);
  if (this.root.key < key) return this.root;
  var n = this.root.left; if (n === null) return null; while (n.right !== null) n = n.right; return n;
};
var tree = new Splay(), n = 0;
function fresh() { var key = random(); tree.insert(key, payload(5, "" + key)); return key; }
for (var i = 0; i < 600; i++) fresh();
for (var j = 0; j < 1500; j++) { var key = fresh(); var g = tree.greatest(key); tree.remove(g === null ? key : g.key); n = (n + key * 1000) | 0; }
print(n, tree.root.key * 1000 | 0);
