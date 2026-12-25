const far = "if (absent) {" + "absent.f(1, 2, 3);".repeat(8000) + "}";
const run = body => {
  const results = ["", far].map(filler => {
    try { return String(Function("absent", "a", "b", "o", body.replaceAll("FAR", filler))(null, 1, 2, { x: 1, f() { return this.x } })) } catch (e) { return e.name + ": " + e.message }
  });
  console.log(results[0], results[0] === results[1] || results[1]);
};
run("with (o) { x += 5; b = f() } FAR return [o.x, b]");
run("eval('var v = 1'); v += 2; FAR return [v, delete v, typeof v]");
run("let s = ''; for (const i of [1, 2, 3]) { try { if (i === 2) continue; FAR s += i } finally { s += 'f' } } return s");
run("switch (b) { case 1: a = 5; FAR case 2: a = 7; break; default: a = 9 } return a");
run("out: for (let i = 0; i < 4; i++) { for (let k in o) { if (i === a) continue out; if (i === 3) break out; b += i + k } FAR } return b");
run("return [...function* () { try { let n = 0; while (n < 3) { FAR yield n++ } } finally { yield 'end' } }()]");
run("const { q = a < b ? 'lt' : 'ge', ...r } = o; FAR return q + Object.keys(r) + (o?.y?.z ?? 'none')");
