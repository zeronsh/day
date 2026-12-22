function build(n) {
  let body = "";
  for (let i = 0; i < n; i++) body += "x = (x * 3 + i) % 1009;\n";
  return `
  let boxed = 1, plain = 2; var total = 0;
  const get = () => boxed, set = function (v) { boxed = v; return () => boxed + total; };
  function hoisted() { return total + boxed; }
  class A { #p = 5; static s = 7; field = () => this.#p + boxed; get g() { return this.#p; } }
  const out = [];
  for (let i = 0; i < 3; i++) {
    let x = i;
    const seen = () => x + ":" + i;
    if (i === 1) { out.push("skip"); continue; }
    ${body}
    total += x;
    set(boxed + 1);
    try { if (i == 2) throw new Error("e" + i); out.push(seen()); } catch (e) { const f = () => e.message + x; out.push(f()); } finally { const g = () => "f" + i; out.push(g()); }
  }
  out.push(get(), hoisted(), set(9)(), new A().field(), new A().g, A.s, plain);
  return out.join();`;
}
for (const n of [10, 16000]) console.log(n, new Function(build(n))(), (0, eval)("(function(){" + build(n) + "})()"));
