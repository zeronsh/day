const show = (label, v) => console.log(label, JSON.stringify(v));
const keys = o => { const r = []; for (const k in o) r.push(k); return r; };
show("order", keys({ b: 1, 2: 0, a: 1, 1: 0, [Symbol("s")]: 1 }));
show("array", keys([5, , 7]));
show("string", keys("ab"));
show("nullish", [keys(null), keys(undefined), keys(1), keys(true)]);
class P { constructor() { this.x = 1; } m() { } }
P.prototype.shared = 1;
show("class", keys(new P));
show("class again", keys(new P));
P.prototype.late = 1;
show("late prototype property", keys(new P));
delete P.prototype.late;
show("deleted again", keys(new P));
const base = { a: 1, b: 2 };
const derived = Object.create(base, { a: { value: 1, enumerable: false }, c: { value: 1, enumerable: true } });
show("shadowed", keys(derived));
{
	const o = { a: 1, b: 2, c: 3, d: 4 }, seen = [];
	for (const k in o) { seen.push(k); delete o.c; o.e = 1; }
	show("delete while running", seen);
	const p = { a: 1, b: 2 }, again = [];
	for (const k in p) { again.push(k); if (k === "a") { delete p.b; p.b = 3; } }
	show("deleted and added back", again);
	const q = { a: 1, b: 2 }, hidden = [];
	for (const k in q) { hidden.push(k); Object.defineProperty(q, "b", { enumerable: false }); }
	show("hidden while running", hidden);
	const arr = [1, 2, 3], idx = [];
	for (const i in arr) { idx.push(i); arr.length = 2; }
	show("truncated", idx);
	for (const i in [7]) show("index type", typeof i);
	const inherited = Object.create({ x: 1, y: 2 }), up = [];
	for (const k in inherited) { up.push(k); delete Object.getPrototypeOf(inherited).y; }
	show("deleted on prototype", up);
}
{
	const log = [];
	const p = new Proxy({ a: 1, b: 2 }, {
		ownKeys(t) { log.push("ownKeys"); return Reflect.ownKeys(t); },
		getPrototypeOf(t) { log.push("proto"); return null; },
		getOwnPropertyDescriptor(t, k) { return Reflect.getOwnPropertyDescriptor(t, k); },
	});
	show("proxy", keys(p));
	show("proxy traps", log.slice(0, 2));
	const fn = function (a, b) { };
	fn.z = 1;
	show("function", keys(fn));
	show("typed array", keys(new Uint8Array(2)));
	const many = {};
	for (let i = 0; i < 300; i++) many["k" + i] = i;
	show("many", keys(many).length);
	delete many.k5;
	show("many after delete", keys(many).length);
	show("many repeated", keys(many).length);
	many.k5 = 1;
	show("many re-added", [keys(many).length, keys(many).pop()]);
	let last;
	for (var v in { p: 1, q: 2 }) last = v;
	show("var", [v, last]);
	const target = {};
	for (target.k in { r: 1 });
	show("member target", target);
	const nested = [];
	for (const i in { a: 1, b: 2 }) for (const j in { c: 1, d: 2 }) nested.push(i + j);
	show("nested", nested);
	const fns = [];
	for (const k in { a: 1, b: 2 }) fns.push(() => k);
	show("fresh binding", fns.map(f => f()));
}
