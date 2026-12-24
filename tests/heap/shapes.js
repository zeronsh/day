var hash = 0, protos = [];
function note(x) { hash = (hash * 33 + x) | 0; }
function P(n) { this.id = n; }
P.prototype.name = "p";
function grow(o, n, from) { for (var i = 0; i < n; i++) o["f" + (from + i) % 97] = i; return o; }
function sum(o) { var t = 0; for (var i = 0; i < 97; i++) { var v = o["f" + i]; if (v !== undefined) t = t + v * (i + 1) | 0; } return t; }
var keep = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
for (var r = 0; r < 1500; r++) {
  var o = r % 3 === 0 ? new P(r) : r % 3 === 1 ? { z: r } : {};
  grow(o, r % 40, r * 7);
  if (r % 5 === 0) grow(o, 97, 0);
  if (r % 11 === 0) { for (var d = 0; d < 97; d += 3) delete o["f" + d]; grow(o, 9, r); }
  if (r % 13 === 0) { P.prototype["f" + r % 97] = r; P.prototype.extra = r; }
  keep[r % 16] = o;
  note(sum(keep[(r * 5) % (r < 16 ? r + 1 : 16)]));
  note(o.name === undefined ? 1 : 2);
  note(o.extra === undefined ? 1 : o.extra);
}
print(hash);
