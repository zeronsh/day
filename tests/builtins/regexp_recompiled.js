function changed(source, flags, place) {
  const r = /a/g;
  r.lastIndex = { valueOf() { r.compile(source, flags); return place; } };
  return r;
}
for (const [source, flags, place] of [["b", "g", 0], ["b", "g", 2], ["(b)", "", 9], ["(b)(c)?", "y", 1], ["b", "g", 9]]) {
  const r = changed(source, flags, place);
  const m = r.exec("abab");
  print(source, flags, place, m && m.index, m && m.length, r.lastIndex, r.source);
  const q = changed(source, flags, place);
  print(q.test("abab"), q.lastIndex);
}
for (const text of ["", "a", "ab", "\u0100b", "x".repeat(20), "x".repeat(70) + "\u0100"]) {
  const m = /(?:)(.?)()(z)?(.*)/.exec(text);
  print(m.length, JSON.stringify(m), m.index, m.input === text);
}
let found = 0;
for (let k = 0; k < 20; k++) if (/b/.exec(k % 2 ? "abc" : "xyz")) found++;
print(found, /b/.exec("x") === null, /b/.exec("b") === null, !"x".match(/b/g), "x".match(/b/) == null);
for (const unit of ["/", "\n", "\r", "\u2028", "\u2029", "[/]", "\\/", "\\\n", "z", "\u0100"]) for (const n of [3, 70]) {
  const source = "a".repeat(n) + unit + "b".repeat(n);
  const shown = new RegExp(source).source;
  print(n, JSON.stringify(shown.slice(n, -n)), new RegExp(shown).test("a".repeat(n) + unit.replace(/^\\|[\[\]]/g, "") + "b".repeat(n)));
}
