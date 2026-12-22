const log = (...a) => console.log(...a.map(String));
const t = (n, f) => { let r; try { r = f(); } catch (e) { r = "throws " + (e && e.name || e); } log(n, r); };
class O { #a = "outer"; static t(o) { let f; class I extends (f = (x) => x.#a, Object) { #a = 1; } return f(o); }
  static u(o) { let f; class I extends (f = (x) => eval("x.#a"), Object) { #a = 1; } return f(o); }
  static v(o) { let f; class I extends (f = class { z = o.#a }, Object) { #a = 1; } return new f().z; } }
t("p1", () => O.t(new O)); t("p2", () => O.u(new O)); t("p3", () => O.v(new O));
t("p4", () => eval("class A extends (x => x.#q) { #q }"));
t("e1", () => { const it = (l) => ({ [Symbol.iterator]: () => ({ next: () => ({ get done() { l.push("done"); return false; }, get value() { l.push("value"); return 1; } }), return() { l.push("return"); return {}; } }) }); const l = []; [,] = it(l); l.push("/"); let [, , x] = it(l); l.push("/"); (([,]) => 0)(it(l)); l.push("/");  [, ...l.z] = [1, 2]; return l.join(); });
