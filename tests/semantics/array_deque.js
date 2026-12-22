var log = console.log;
var seed = 12345; function rnd(n) { seed = (seed * 1103515245 + 12345) & 0x7fffffff; return seed % n; }
var sum = 0;
for (var round = 0; round < 60; round++) {
  var a = [], b = [], big = round % 3 == 0;
  if (round % 5 == 1) a.tag = "t";
  if (round % 7 == 2) { a = [1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20]; b = a.slice().join().split(",").map(Number); }
  for (var i = 0; i < 1500; i++) {
    var op = rnd(9), k = rnd(big ? 40 : 4), s = b.length ? rnd(b.length + 1) : 0;
    if (rnd(2)) s = Math.min(s, rnd(12));
    var items = []; for (var j = 0; j < k; j++) items.push(rnd(5) ? i * 100 + j : { v: i });
    var x, y;
    switch (op) {
      case 0: case 1: x = a.unshift(...items); b = items.concat(b); y = b.length; break;
      case 2: x = a.shift(); y = b[0]; b = b.slice(1); break;
      case 3: x = a.pop(); y = b[b.length - 1]; b = b.slice(0, -1); break;
      case 4: x = a.push(...items); b = b.concat(items); y = b.length; break;
      case 5: case 6: x = a.splice(s, k, ...items.slice(0, rnd(3))).length; { var n = Math.min(k, b.length - s); y = n; } b = null; b = a.slice(); break;
      case 7: { var it = items, r = rnd(k + 2); var c = b.slice(0, s).concat(it, b.slice(s + r)); x = a.splice(s, r, ...it).length; y = Math.min(r, b.length - s); b = c; break; }
      case 8: if (a.length > 300 && rnd(3) == 0) { a.length = 50; b = b.slice(0, 50); } x = y = 0; break;
    }
    if (x !== y || a.length !== b.length) throw new Error("mismatch " + op + " " + x + " " + y);
    if (i % 7 == 0) for (var j = 0; j < b.length; j++) if (a[j] !== b[j]) throw new Error("element " + j + " op " + op);
  }
  sum += a.length;
}
log(sum);
