function set(o, v) { o.p = v; return o; }
function strictSet(o, v) { "use strict"; o.p = v; return o; }
for (let i = 0; i < 4; i++) P(set({}, i));
const proto = {}; const mk = () => Object.create(proto);
for (let i = 0; i < 4; i++) P(set(mk(), i));
Object.defineProperty(proto, "p", { value: 0, writable: false, configurable: true });
P(set(mk(), 9), T(() => strictSet(mk(), 9)));
Object.defineProperty(proto, "p", { set(v) { this._p = v; }, get() { return "g"; }, configurable: true });
P(set(mk(), 10), strictSet(mk(), 11));
delete proto.p; P(set(mk(), 12), strictSet(mk(), 13));
Object.defineProperty(proto, "p", { get() { return 1; }, configurable: true }); P(set(mk(), 14), T(() => strictSet(mk(), 14)));
delete proto.p;
Object.setPrototypeOf(proto, { set p(v) { this.q = v; } }); P(set(mk(), 15));
Object.setPrototypeOf(proto, Object.prototype); P(set(mk(), 16));
const sealed = Object.preventExtensions({ a: 1 }); P(set(sealed, 1), T(() => strictSet(sealed, 1)));
const frozen = Object.freeze({ p: 1 }); P(set(frozen, 2), T(() => strictSet(frozen, 2)));
const o = { p: 1, z: 2 }; for (let i = 0; i < 4; i++) set(o, i);
Object.defineProperty(o, "p", { writable: false }); P(set(o, 50), T(() => strictSet(o, 50)));
Object.defineProperty(o, "p", { writable: true }); P(set(o, 51));
const same = [{ p: 1 }, { p: 2 }, { p: 3 }]; Object.freeze(same[1]); P(same.map((x) => set(x, 7)));
P(T(() => set(5, 1)), T(() => strictSet(5, 1)), T(() => set(null, 1)), T(() => set("s", 1)));
Object.defineProperty(Number.prototype, "p", { set(v) { P(typeof this, v); }, configurable: true }); set(5, "num"); strictSet(5, "num"); delete Number.prototype.p;
const grow = {}; for (let i = 0; i < 300; i++) grow["f" + i] = i; let t = 0; for (const k in grow) t += grow[k]; P(t, grow.f0, grow.f299);
for (let i = 0; i < 300; i += 2) delete grow["f" + i]; t = 0; for (const k in grow) t += grow[k]; P(t, "f2" in grow, Object.keys(grow).length);
for (let i = 0; i < 300; i += 2) grow["f" + i] = 1; P(Object.keys(grow).slice(-3), Object.keys(grow)[0]);
function add3(o) { o.a = 1; o.b = 2; o.c = 3; return o; }
P(add3({}), add3({ c: 0 }), add3([]), add3(function () {}).c, add3(Object.create({ b: 5 })), add3(new (class { #x; a = 0; })()));
const inc = (o) => { o.n++; o.n += 2; o.n **= 2; return o.n; };
P(inc({ n: 1 }), inc({ n: "3" }), inc({ n: 2147483646 }), inc({}), inc({ get n() { return 4; }, set n(v) { P("set", v); } }));
const swap = (o) => { delete o.a; o.a = 1; return Object.keys(o).join(); };
for (let i = 0; i < 5; i++) P(swap({ a: 0, b: 1 }));
