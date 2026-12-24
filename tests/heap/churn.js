var total = 0;
var shared = 1;
let lexical = 5;
const fixed = 7;
function note(x) { total = (total * 31 + x) | 0; shared = shared + 1 | 0; lexical = lexical + fixed | 0; }
function get(o) { return o.a; }
function absent(o) { return o.none; }
function many(o, k) { return o[k]; }
function put(o, k, v) { o[k] = v; }
function add(o, v) { o.x = v; o.y = v + 1; o.z = v + 2; return o.x + o.y + o.z; }
function maker(n) {
  function Thing(v) { this.a = v; this.b = v + n; this.c = this.a + this.b; }
  Thing.prototype.sum = function () { return this.a + this.b + this.c; };
  if (n % 3 === 0) Thing.prototype.none = n;
  if (n % 7 === 0) put(Thing.prototype, "p" + n, n);
  return Thing;
}
function List(v, next) { this.v = v; this.next = next; }
var ring = [null, null, null, null, null, null, null];
function round(n) {
  var T = maker(n);
  var last = null, i;
  for (i = 0; i < 12; i++) {
    var t = new T(i);
    note(t.sum());
    note(get(t));
    var miss = absent(t);
    note(miss === undefined ? 3 : miss);
    last = new List(t, last);
  }
  ring[n % 7] = last;
  var o = {};
  for (i = 0; i < 6; i++) {
    var k = "k" + (n % 50) + "_" + i;
    note(many(o, k) === undefined ? 1 : 2);
    put(o, k, i);
    note(many(o, k));
    note(many(o, "q" + n + i) === undefined ? 5 : 6);
  }
  note(add({}, n));
  note(add({ a: n, b: 2 }, n));
  var lit = { a: n, r: [n, n + 1, { a: 4 }], s: "s" + n };
  note(get(lit) + get(lit.r[2]) + lit.r.length + lit.s.length);
  note(get({ b: 1, a: n }) + get({ c: 1, b: 1, a: n }) + get({ d: 1, a: n }));
  for (var j = 0; j < 7; j++) {
    var at = ring[j];
    while (at !== null) { note(at.v.sum()); at = at.next; }
  }
}
function run(rounds) { for (var n = 0; n < rounds; n++) round(n); }
run(400);
print(total, shared, lexical);
