const log = [];
const show = (label, v) => console.log(label, JSON.stringify(v));
function trace(fn) { log.length = 0; let r; try { r = fn(); } catch (e) { r = "threw " + (e instanceof Error ? e.name : e); } show(r === undefined ? "undefined" : String(r), log); }
function source(n, extra) {
	let i = 0;
	return Object.assign({
		[Symbol.iterator]() { log.push("open"); return this; },
		next() { log.push("next"); return i < n ? { value: i++, done: false } : { value: "end", done: true }; },
		return(v) { log.push("return"); return {}; },
	}, extra);
}
trace(() => { for (const x of source(3)) log.push(x); });
trace(() => { for (const x of source(3)) if (x == 1) break; });
trace(() => { for (const x of source(3)) throw new RangeError("body"); });
trace(() => { for (const x of source(3, { return() { log.push("return"); throw 1; } })) throw "body wins"; });
trace(() => { for (const x of source(3, { return() { log.push("return"); throw "return wins"; } })) break; });
trace(() => { for (const x of source(3, { return() { return 1; } })) break; });
trace(() => { for (const x of source(3, { return: undefined })) break; });
trace(() => { for (const x of source(3, { return: null })) break; });
trace(() => { for (const x of source(3, { next() { throw "next"; } })) break; });
trace(() => { for (const x of source(3, { next() { return 1; } })) break; });
trace(() => { for (const x of source(3, { next: undefined })) break; });
trace(() => { outer: for (const a of source(2)) for (const b of source(2)) { log.push([a, b]); continue outer; } });
trace(() => { for (const x of source(3)) return "early"; });
trace(() => { const [a, b] = source(5); return a + ":" + b; });
trace(() => { const [a, b, c] = source(1); return [a, b, c].map(String).join(); });
trace(() => { const [a, ...rest] = source(4); return rest.join("|"); });
trace(() => { const [] = source(4); });
trace(() => { const [, , c] = source(4); return c; });
trace(() => { const [a = log.push("default")] = source(0); return a; });
trace(() => { let o = {}; [o.x, o.y] = source(5); return o.x + "" + o.y; });
trace(() => { [({ get a() { return 1; } }, null).x] = source(5); });
trace(() => { return Math.max(...source(4), ...[7], ..."12"); });
trace(() => { return [...source(2), ...new Set([5, 5, 6]), ...new Map([[1, 2]]).keys()].join(); });
for (const bad of [undefined, null, 1, {}, { [Symbol.iterator]: 1 }, { [Symbol.iterator]() { return 1; } }]) trace(() => { for (const x of bad) ; });
{
	const a = [1, 2, 3], seen = [];
	for (const x of a) { seen.push(x); if (a.length < 6) a.push(x * 10); }
	show("growing", seen);
	const b = [1, 2, 3, 4], cut = [];
	for (const x of b) { cut.push(x); b.length = 2; }
	show("shrinking", cut);
	show("holes", [...[1, , 3]].map(String));
	for (const x of [, "h"]) show("hole", [typeof x]);
	const mixed = [0.5, "s", null, undefined, true, NaN, -0];
	const out = [];
	for (const x of mixed) out.push(Object.is(x, -0) ? "-0" : String(x));
	show("mixed", out);
	class Sub extends Array { }
	show("subclass", [...Sub.from([4, 5])]);
	class Rev extends Array { *[Symbol.iterator]() { for (let i = this.length; i--;) yield this[i]; } }
	show("own iterator", [...Rev.from([4, 5])]);
	const own = [1, 2];
	own[Symbol.iterator] = function* () { yield "own"; };
	show("instance iterator", [...own]);
	const tagged = [1, 2];
	tagged.extra = true;
	show("extra property", [...tagged]);
	const p = Object.create([7, 8]);
	show("inherits from array", [...p]);
	const frozen = Object.freeze([1, 2, 3]);
	let sum = 0;
	for (const x of frozen) sum += x;
	show("frozen", sum);
	show("typed", [...new Uint8Array([1, 2, 300])]);
	show("string", [..."a\u{1f600}b\ud800"].map(s => s.length));
	(function () { show("arguments", [...arguments]); })(1, "x");
	let [x, y] = [1, 2];
	[x, y] = [y, x];
	show("swap", [x, y]);
	const holder = {};
	for (holder.k of [1, 2]);
	for (const [k, v] of Object.entries({ a: 1, b: 2 })) show(k, v);
	show("member target", holder);
	const fns = [];
	for (const i of [1, 2, 3]) fns.push(() => i);
	show("fresh binding", fns.map(f => f()));
}
{
	const proto = Object.getPrototypeOf([][Symbol.iterator]());
	const original = proto.next;
	let calls = 0;
	proto.next = function () { calls++; return original.call(this); };
	for (const x of [1, 2]);
	const [q] = [3];
	proto.next = original;
	show("patched next", calls);
	const values = Array.prototype[Symbol.iterator];
	Array.prototype[Symbol.iterator] = function* () { yield "patched"; };
	const patched = [...[1, 2]];
	const [first] = [9];
	Array.prototype[Symbol.iterator] = values;
	show("patched iterator", [patched, first, [...[1, 2]]]);
	proto.return = function () { calls = "returned"; return {}; };
	for (const x of [1, 2]) break;
	delete proto.return;
	show("added return", calls);
	calls = 0;
	for (const x of [1, 2, 3]) {
		if (x === 1) Array.prototype[Symbol.iterator] = () => { throw "unused"; };
		calls++;
	}
	Array.prototype[Symbol.iterator] = values;
	show("patched while running", calls);
	Object.prototype.return = function () { calls = "object return"; return {}; };
	for (const x of [1, 2]) break;
	const [z] = [1, 2];
	delete Object.prototype.return;
	show("return on Object.prototype", calls);
}
{
	function* g() { try { yield 1; yield 2; } finally { log.push("finally"); } }
	trace(() => { for (const x of g()) log.push(x); });
	trace(() => { for (const x of g()) break; });
	trace(() => { const [a] = g(); return a; });
	trace(() => { const [a, b, c] = g(); return c; });
	function* outer() { const r = yield* g(); yield* [7, 8]; yield* "ab"; return r; }
	trace(() => [...outer()].join());
}
