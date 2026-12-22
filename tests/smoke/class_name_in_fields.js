const show = (label, ...values) => console.log(label, values.join(" "));
{
  class C { f = C; g = () => C; h = eval("C"); ["i"] = C; #p = C; p() { return this.#p; } }
  const c = new C(), D = C;
  show("plain", c.f === D, c.g() === D, c.h === D, c.i === D, c.p() === D);
  C = null;
  const d = new D();
  show("reassigned", d.f === D, d.g() === D, d.h === D, d.i === D, d.p() === D);
}
{
  const K = class Inner { f = Inner; g = () => () => Inner; h = (() => eval("Inner"))(); };
  const k = new K();
  show("expression", k.f === K, k.g()() === K, k.h === K);
}
{
  class A { a = A; }
  class B extends A { b = B; c = () => [A, B]; }
  const b = new B(1, 2, 3);
  show("derived", b.a === A, b.b === B, b.c()[0] === A, b.c()[1] === B);
}
{
  class C { [(() => "k")()] = C; static s = C; static { this.t = C; } n = class C { m = C; }; }
  const c = new C(), n = new c.n();
  show("late", c.k === C, C.s === C, C.t === C, n.m === c.n, c.n !== C);
}
{
  class C { f = (() => { try { C = 1; } catch (e) { return e.name; } })(); g = typeof C; }
  const c = new C();
  show("constant", c.f, c.g);
}
{
  const made = [];
  for (let i = 0; i < 3; i++) made.push(class C { i = i; self = C; });
  show("loop", ...made.map((C, i) => { const c = new C(); return c.self === C && c.i === i; }));
}
{
  class List { next = null; static of(...v) { let l = null; for (const x of v) { const n = new List(); n.next = l; n.v = x; l = n; } return l; } kind = List.name; make = () => new List(); }
  const l = List.of(1, 2, 3);
  show("use", l.v, l.next.next.v, l.kind, l.make() instanceof List);
}
{
  class C { constructor() { try { C = 1; } catch (e) { this.e = e.name; } this.c = C; } m() { C = 2; } }
  const c = new C();
  show("constructor", c.e, c.c === C);
}
{
  class C { constructor() { this.c = C; this.d = eval("C"); try { eval("C = 1"); } catch (e) { this.e = e.name; } } m() { return eval("C"); } }
  const c = new C();
  show("eval", c.c === C, c.d === C, c.e, c.m() === C);
}
{
  class A {}
  class C extends A { c = C; m = () => eval("C"); static s = eval("C"); static { this.q = () => eval("C"); } }
  const c = new C();
  show("eval derived", c.c === C, c.m() === C, C.s === C, C.q() === C);
}
{
  class A {}
  class C extends A { constructor() { super(); this.x = C; } c = C; m() { C = 1; } }
  const c = new C();
  show("derived constructor", c.c === C, c.x === C);
}
