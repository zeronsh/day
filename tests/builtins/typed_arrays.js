let failures = 0, checks = 0;
function show(v) { return typeof v === "bigint" ? v + "n" : Object.is(v, -0) ? "-0" : ArrayBuffer.isView(v) || Array.isArray(v) ? "[" + Array.from(v, show).join() + "]" : String(v); }
function same(actual, expected, label) {
	checks++;
	const a = show(actual), e = show(expected);
	if (a !== e) { failures++; if (failures < 30) console.log("FAIL", label, "\n  actual  ", a.slice(0, 200), "\n  expected", e.slice(0, 200)); }
}
function throws(type, fn, label) {
	checks++;
	try { fn(); } catch (e) { if (e instanceof type) return; failures++; console.log("FAIL", label, "threw", String(e)); return; }
	failures++; console.log("FAIL", label, "did not throw");
}
let seed = 12345;
function random() { seed = Math.imul(seed ^ (seed >>> 15), 0x2c1b3c6d) + 0x9e3779b9 | 0; return ((seed ^ (seed >>> 12)) >>> 0) / 4294967296; }

const NUMERIC = [Int8Array, Uint8Array, Uint8ClampedArray, Int16Array, Uint16Array, Int32Array, Uint32Array, Float32Array, Float64Array];
if (typeof Float16Array === "function") NUMERIC.push(Float16Array);
const BIG = [BigInt64Array, BigUint64Array];

const samples = [0, -0, 1, -1, 0.5, 1.5, 2.5, -0.5, -1.5, 127, 128, 254.5, 255, 255.5, 256, 300, -128, -129, 32767, 32768, 65535, 65536, 65537.9,
	2147483647, 2147483648, 4294967295, 4294967296, 4294967297, -2147483648, -2147483649, 1e10, 1e17, 2 ** 53, 2 ** 63, 2 ** 64 + 4096, 2 ** 84, 1e300, -1e300,
	Infinity, -Infinity, NaN, 1e-300, 0.1, 65504, 65520, 5.960464477539063e-8];
function model(name, x) {
	const wrap = (bits, signed) => {
		if (!Number.isFinite(x)) return 0;
		const n = BigInt(Math.trunc(x));
		return Number(signed ? BigInt.asIntN(bits, n) : BigInt.asUintN(bits, n));
	};
	switch (name) {
	case "Int8Array": return wrap(8, true);
	case "Uint8Array": return wrap(8, false);
	case "Int16Array": return wrap(16, true);
	case "Uint16Array": return wrap(16, false);
	case "Int32Array": return wrap(32, true);
	case "Uint32Array": return wrap(32, false);
	case "Uint8ClampedArray": {
		if (!(x > 0)) return 0;
		if (x >= 255) return 255;
		const f = Math.floor(x), d = x - f;
		return d < 0.5 ? f : d > 0.5 ? f + 1 : f + (f & 1);
	}
	case "Float32Array": return Math.fround(x);
	case "Float16Array": return Math.f16round(x);
	}
	return x;
}
for (const T of NUMERIC) {
	const expected = samples.map(x => model(T.name, x));
	const a = new T(samples.length), b = new T(samples.length);
	for (let i = 0; i < samples.length; i++) a[i] = samples[i];
	same(a, expected, T.name + " element store");
	same(new T(samples), expected, T.name + " from array");
	same(new T(new Float64Array(samples)), expected, T.name + " from Float64Array");
	b.set(samples);
	same(b, expected, T.name + " set array");
	same(T.from(samples), expected, T.name + " from");
	same(T.of(...samples), expected, T.name + " of");
	const read = [];
	for (let i = 0; i <= samples.length; i++) read.push(a[i]);
	same(read, [...expected, undefined], T.name + " element load");
	same(new T(1).fill(samples[9])[0], expected[9], T.name + " fill");
	for (const S of NUMERIC) {
		const s = new S([0, 1, 2, 100, 127]);
		same(new T(s), [0, 1, 2, 100, 127], S.name + " to " + T.name);
	}
}
for (const T of BIG) {
	const a = new T([0n, -1n, 2n ** 63n, 2n ** 64n + 5n, -(2n ** 63n)]);
	same(a, a instanceof BigInt64Array ? [0n, -1n, -(2n ** 63n), 5n, -(2n ** 63n)] : [0n, 2n ** 64n - 1n, 2n ** 63n, 5n, 2n ** 63n], T.name);
	throws(TypeError, () => { a[0] = 1; }, T.name + " number store");
	throws(TypeError, () => new T([1]), T.name + " number init");
	throws(TypeError, () => new Uint8Array(a), T.name + " mixed content");
	same([a.indexOf(5n), a.includes(-1n), a.indexOf(5), a.lastIndexOf(0n)], [3, T === BigInt64Array, -1, 0], T.name + " search");
	same(new T([3n, 1n, 2n]).sort((x, y) => (x < y ? 1 : -1)), [3n, 2n, 1n], T.name + " comparator");
}

{
	const load = (a, i) => a[i], store = (a, i, v) => { a[i] = v; };
	const plain = [7, 8], object = { 0: 9, 1: 10 };
	const all = NUMERIC.map(T => new T([3, 4]));
	for (let round = 0; round < 3; round++) {
		for (const a of all) { store(a, 1, 5 + round); same(load(a, 1), 5 + round, "site over many types"); }
		store(plain, 1, round); store(object, 1, round);
		same([load(plain, 1), load(object, 1), load("abc", 1), load(all[0], 2), load(all[0], -1), load(all[0], 0.5), load(all[8], "1")], [round, round, "b", undefined, undefined, undefined, 5 + round], "site mix");
	}
	const hot = new Float64Array(4), get = (a, i) => a[i], put = (a, i, v) => { a[i] = v; };
	for (let i = 0; i < 100; i++) put(hot, i & 3, i / 2);
	same(hot, [48, 48.5, 49, 49.5], "hot store");
	put(hot, 4, 1); put(hot, -1, 1); put(hot, 1, "12"); put(hot, 2, undefined); put(hot, 3, true); put(hot, 0, { valueOf() { return -0; } });
	same(hot, [-0, 12, NaN, 1], "hot store of other values");
	same([get(hot, 0), get(hot, 1), get(hot, 2), get(hot, 4), get(hot, 4294967295)], [-0, 12, NaN, undefined, undefined], "hot load");
	throws(TypeError, () => put(hot, 0, 1n), "bigint into number array");
	throws(TypeError, () => put(hot, 0, Symbol()), "symbol into number array");
	const bits = new Uint32Array([0, 0xfff80000, 1, 0x7ff00000, 0xffffffff, 0xffffffff]);
	const f = new Float64Array(bits.buffer);
	for (let i = 0; i < 3; i++) { const v = get(f, i); same([v, typeof v, v !== v], [NaN, "number", true], "NaN payload"); }
	const u = new Uint32Array(1); put(u, 0, -1); same(get(u, 0) + 1, 4294967296, "uint32 above int range");
	const i8 = new Int8Array(2); i8[0] = 200; i8[1] = 1e20; same([i8[0], i8[1]], [-56, 0], "constant index");
	const at0 = NUMERIC.map(T => { const a = new T(1), seen = []; for (const x of samples) { a[0] = x; seen.push(a[0]); } return seen; });
	at0.forEach((seen, i) => same(seen, samples.map(x => model(NUMERIC[i].name, x)), NUMERIC[i].name + " constant index"));
}

for (const T of [...NUMERIC, ...BIG]) {
	const big = BIG.includes(T);
	for (const n of [0, 1, 2, 5, 17, 39, 41, 79, 81, 159, 161, 700, 3000]) {
		const a = new T(n);
		for (let i = 0; i < n; i++) {
			const x = random() < 0.3 ? Math.floor(random() * 5) : (random() - 0.5) * 2 ** (random() * 40);
			a[i] = big ? BigInt(Math.trunc(x)) * 1000003n : random() < 0.02 ? [NaN, -0, 0, Infinity, -Infinity][Math.floor(random() * 5)] : x;
		}
		const order = (x, y) => x !== x ? (y !== y ? 0 : 1) : y !== y ? -1 : x < y ? -1 : x > y ? 1 : x === 0 && y === 0 ? (Object.is(x, y) ? 0 : Object.is(x, -0) ? -1 : 1) : 0;
		const expected = Array.from(a).sort(order);
		same(a.toSorted(), expected, T.name + " toSorted " + n);
		same(a.toSorted((x, y) => order(y, x)), expected.slice().reverse(), T.name + " comparator " + n);
		same(a.toReversed(), Array.from(a).reverse(), T.name + " toReversed " + n);
		same(a.slice().sort(), expected, T.name + " sort " + n);
		same(a.slice().reverse(), Array.from(a).reverse(), T.name + " reverse " + n);
		if (n) {
			const needle = a[n >> 1], list = Array.from(a);
			same([a.indexOf(needle), a.lastIndexOf(needle), a.includes(needle)], [list.indexOf(needle), list.lastIndexOf(needle), list.includes(needle)], T.name + " search " + n);
			same([a.indexOf(needle, -3), a.lastIndexOf(needle, 3), a.indexOf("1"), a.indexOf(undefined), a.includes(undefined)], [list.indexOf(needle, -3), list.lastIndexOf(needle, 3), -1, -1, false], T.name + " bounded search " + n);
		}
	}
}
{
	const f = new Float64Array([1, NaN, -0, 0]);
	same([f.includes(NaN), f.indexOf(NaN), f.indexOf(0), f.lastIndexOf(-0), new Int32Array(3).includes(NaN)], [true, -1, 2, 3, false], "NaN and zero search");
	same([new Uint8Array([1]).indexOf(257), new Uint8Array([1]).indexOf(1.5), new Float32Array([0.1]).indexOf(0.1)], [-1, -1, -1], "search does not convert");
}

for (const bytes of [16, 4096]) {
	const buffer = new ArrayBuffer(bytes, { maxByteLength: bytes * 4 });
	const views = [];
	for (let i = 0; i < 30; i++) views.push(i % 3 === 0 ? new Uint8Array(buffer) : i % 3 === 1 ? new Uint16Array(buffer, 8) : new Uint8Array(buffer, 4, 8));
	const data = new DataView(buffer), fixed = new DataView(buffer, 4, 8);
	views[0][5] = 77;
	const lengths = () => [views[0].length, views[27].length, views[1].length, views[28].length, views[2].length, views[29].length, views[29].byteOffset];
	same(lengths(), [bytes, bytes, (bytes - 8) / 2, (bytes - 8) / 2, 8, 8, 4], "tracking");
	buffer.resize(bytes * 4);
	same([...lengths(), data.byteLength, views[27][5], views[29][1]], [bytes * 4, bytes * 4, (bytes * 4 - 8) / 2, (bytes * 4 - 8) / 2, 8, 8, 4, bytes * 4, 77, 77], "grown");
	views[0][bytes * 4 - 1] = 9;
	buffer.resize(10);
	same([...lengths(), data.byteLength, views[27][5]], [10, 10, 1, 1, 0, 0, 0, 10, 77], "shrunk");
	throws(TypeError, () => fixed.getInt8(0), "view out of bounds");
	throws(TypeError, () => views[29].fill(1), "array out of bounds");
	buffer.resize(bytes * 4);
	same([...lengths(), fixed.byteLength, views[0][bytes * 4 - 1], views[29][1]], [bytes * 4, bytes * 4, (bytes * 4 - 8) / 2, (bytes * 4 - 8) / 2, 8, 8, 4, 8, 0, 77], "back in bounds and zeroed");
	throws(RangeError, () => buffer.resize(bytes * 4 + 1), "resize above the maximum");
	const moved = buffer.transfer();
	same([buffer.detached, buffer.byteLength, moved.resizable, moved.byteLength, ...lengths(), views[0][5], new Uint8Array(moved)[5]], [true, 0, true, bytes * 4, 0, 0, 0, 0, 0, 0, 0, undefined, 77], "transferred");
	throws(TypeError, () => views[27].slice(), "detached");
	throws(TypeError, () => new Uint8Array(buffer), "new view on detached");
	views[0][0] = 1;
	same([0 in views[0], Object.keys(views[27]).length, views[0].at === views[1].at], [false, 0, true], "keys of a detached array");
}
{
	const small = new Uint8Array([1, 2, 3]), buffer = small.buffer;
	const words = new Uint16Array(buffer, 0, 1);
	words[0] = 0x0505;
	same([small, small.buffer === buffer, buffer.byteLength], [[5, 5, 3], true, 3], "lazy buffer shares memory");
	const moved = buffer.transfer(600);
	same([small.length, moved.byteLength, new Uint8Array(moved).subarray(0, 4)], [0, 600, [5, 5, 3, 0]], "transfer grows");
	const cut = moved.transferToFixedLength(2);
	same([cut.byteLength, new Uint8Array(cut)], [2, [5, 5]], "transfer shrinks");
}
{
	const a = new Uint8Array(20).map((_, i) => i);
	a.copyWithin(3, 0, 10); same(a, [0, 1, 2, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 13, 14, 15, 16, 17, 18, 19], "copyWithin");
	const b = new Uint8Array(16).map((_, i) => i), wide = new Uint16Array(b.buffer, 0, 8);
	wide.set(new Uint8Array(b.buffer, 4, 8)); same(wide, [4, 5, 6, 7, 8, 9, 10, 11], "overlapping set widens");
	const c = new Uint16Array(8).map((_, i) => i * 257), bytes = new Uint8Array(c.buffer);
	bytes.set(c.subarray(0, 8), 4); same(bytes.subarray(4, 12), [0, 1, 2, 3, 4, 5, 6, 7], "overlapping set narrows");
	throws(RangeError, () => a.set([1, 2], 19), "set past the end");
	throws(RangeError, () => a.set([], -1), "set at negative offset");
	same(a.subarray(2, 6).subarray(1).byteOffset, 3, "nested subarray");
	same([a.with(0, 9)[0], a[0]], [9, 0], "with");
	throws(RangeError, () => a.with(20, 1), "with out of range");
	same(new Uint8Array([1, 2, 3]).join("-") + new Float32Array([0.5]) + new Uint8Array(0), "1-2-30.5", "join");
	class Mine extends Uint8Array { static get [Symbol.species]() { return Uint16Array; } }
	const m = new Mine([1, 2, 300]);
	same([m.map(x => x * 300) instanceof Uint16Array, m.map(x => x * 300), m.filter(x => x > 1), m.slice(1).constructor === Uint16Array], [true, [300, 600, 13200], [2, 44], true], "species");
}
{
	const a = new Float64Array(6).map((_, i) => i + 0.5);
	same([a.reduce((x, y) => x + y), a.reduceRight((x, y) => x + "," + y), a.some(x => x > 5), a.every(x => x > 5), a.find(x => x > 2), a.findIndex(x => x > 2), a.findLast(x => x < 3), a.findLastIndex(x => x > 9)], [18, "5.5,4.5,3.5,2.5,1.5,0.5", true, false, 2.5, 2, 2.5, -1], "callbacks");
	same([...a.entries()].join("|") + [...a.keys()] + [...a], "0,0.5|1,1.5|2,2.5|3,3.5|4,4.5|5,5.50,1,2,3,4,50.5,1.5,2.5,3.5,4.5,5.5", "iterators");
	same(Uint8Array.from({ length: 3, 0: 1, 2: 5 }, function (v, i) { return this.k * (v | 0) + i; }, { k: 10 }), [10, 1, 52], "from array-like with map");
	same(Uint8Array.from(new Set([3, 4])), [3, 4], "from iterable");
	same(new Uint8Array(new Set([5, 6])), [5, 6], "constructed from iterable");
	throws(TypeError, () => Uint8Array(1), "call without new");
	throws(RangeError, () => new Uint8Array(-1), "negative length");
	throws(RangeError, () => new Uint16Array(new ArrayBuffer(3)), "unaligned length");
	throws(RangeError, () => new Uint16Array(new ArrayBuffer(4), 1), "unaligned offset");
	same([Object.getOwnPropertyDescriptor(a, 0).writable, Object.getOwnPropertyDescriptor(a, "6"), "1.5" in a, "-0" in a, Reflect.set(a, 9, 1), Reflect.defineProperty(a, 9, { value: 1 }), Reflect.defineProperty(a, 0, { value: 8 }), a[0], delete a[9], Reflect.deleteProperty(a, 0)], [true, undefined, false, false, true, false, true, 8, true, false], "integer-indexed object");
	throws(TypeError, () => Object.freeze(new Uint8Array(1)), "freeze");
	const child = Object.create(a); child[1] = 99; child[20] = 1;
	same([a[1], Object.keys(child).join()], [1.5, "1"], "set through the prototype chain");
	a.extra = 1; same([a.extra, Object.keys(a).length], [1, 7], "named property");
}
{
	const v = new DataView(new ArrayBuffer(16), 1);
	v.setFloat64(0, Math.PI); v.setInt16(8, -2, true);
	same([v.getUint8(0), v.getFloat64(0), v.getInt16(8), v.getInt16(8, true), v.getBigUint64(0), v.getUint32(1, true)], [64, Math.PI, -257, -2, 4614256656552045848n, 1425744137], "DataView");
	throws(RangeError, () => v.getFloat64(8), "DataView past the end");
	throws(RangeError, () => v.getInt8(-1), "DataView negative");
	const i = new Int32Array(new SharedArrayBuffer(8));
	same([Atomics.add(i, 0, 5), Atomics.sub(i, 0, 2), Atomics.or(i, 0, 8), Atomics.and(i, 0, 9), Atomics.xor(i, 0, 1), Atomics.exchange(i, 0, 40), Atomics.compareExchange(i, 0, 40, 41), Atomics.compareExchange(i, 0, 40, 42), Atomics.load(i, 0), Atomics.store(i, 1, 3.7), Atomics.notify(i, 0), i[1]], [0, 5, 3, 11, 9, 8, 40, 41, 41, 3, 0, 3], "Atomics");
	same([Atomics.wait(i, 0, 0), Atomics.wait(i, 0, 41, 1)], ["not-equal", "timed-out"], "Atomics.wait");
	const g = new SharedArrayBuffer(4, { maxByteLength: 64 }), view = new Uint8Array(g);
	g.grow(32); view[31] = 6;
	same([view.length, g.byteLength, g.growable, new Uint8Array(g.slice(30))], [32, 32, true, [0, 6]], "growable shared buffer");
}
{
	const live = [];
	for (let i = 0; i < 4000; i++) {
		const a = new Uint32Array(i % 200 + 1).fill(i);
		if (i % 16 === 0) live.push([i, a, i % 32 ? a.buffer : null, a.subarray(a.length >> 1)]);
	}
	let bad = 0;
	for (const [i, a, b, s] of live) if (a[0] !== i || a[a.length - 1] !== i || s[0] !== i || (b && new Uint32Array(b)[0] !== i)) bad++;
	same(bad, 0, "contents survive collections");
}
if (Uint8Array.fromBase64) {
	for (let n = 0; n < 70; n++) {
		const a = new Uint8Array(n).map(() => random() * 256);
		const text = a.toBase64(), hex = a.toHex();
		same([Uint8Array.fromBase64(text), Uint8Array.fromHex(hex), Uint8Array.fromBase64(a.toBase64({ alphabet: "base64url", omitPadding: true }), { alphabet: "base64url" })], [a, a, a], "base64 and hex " + n);
		same(Uint8Array.fromBase64(text.replace(/(.{7})/g, "$1 \n")), a, "base64 with spaces " + n);
		const into = new Uint8Array(20), result = into.setFromBase64(text);
		same(result.written, n <= 20 ? n : 18, "setFromBase64 " + n);
	}
	throws(SyntaxError, () => Uint8Array.fromBase64("a"), "short base64");
	throws(SyntaxError, () => Uint8Array.fromBase64("AB=C"), "bad padding");
	throws(SyntaxError, () => Uint8Array.fromHex("abc"), "odd hex");
}
for (const T of [Uint8Array, Int16Array, Float32Array, Float64Array, BigInt64Array]) {
	const zero = T === BigInt64Array ? 0n : 0, one = T === BigInt64Array ? 1n : 1;
	for (const length of [0, 2, 6]) {
		const buffer = new ArrayBuffer(length * T.BYTES_PER_ELEMENT, { maxByteLength: 4096 });
		const grown = new T(buffer);
		const kept = Array.from({ length: 50 }, () => new T(4));
		const result = grown.with(length + 3, { valueOf() { buffer.resize(4096); return one; } });
		same(result, new T(length), "with beyond the copy " + length);
		for (const k of kept) same(k, new T(4).fill(zero), "neighbours of a copy");
	}
}
console.log(failures === 0 ? "ok" : failures + " failures");
