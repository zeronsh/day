let failures = 0;
function same(actual, expected, label) {
	const a = JSON.stringify(actual), e = JSON.stringify(expected);
	if (a !== e) { failures++; console.log("FAIL", label, "\n  actual  ", a, "\n  expected", e); }
}
function throws(type, fn, label) {
	try { fn(); } catch (e) { if (e instanceof type) return; failures++; console.log("FAIL", label, "threw", String(e)); return; }
	failures++; console.log("FAIL", label, "did not throw");
}
function holes(a) { const out = []; for (let i = 0; i < a.length; i++) out.push(i in a ? a[i] : "hole"); return out; }

{
	const a = [1, 2, 3, 4];
	const seen = [];
	a.forEach((v, i) => { seen.push(v); if (i === 0) a.push(9); if (i === 1) a.pop(), a.pop(); });
	same(seen, [1, 2, 3], "forEach sees truncation but not growth");
	const b = [1, 2, 3, 4];
	same(b.map((v, i) => { if (i === 0) b.length = 2; return v * 2; }).length, 4, "map keeps original length");
	same(holes([1, 2, 3].map((v, i, self) => { delete self[2]; return v; })), [1, 2, "hole"], "map skips deleted");
	const c = [5, 6, 7];
	same(c.filter((v, i) => { c[i + 1] = 100; return true; }), [5, 100, 100], "filter reads live values");
	const d = [1, 2, 3];
	same(d.reduce((x, v, i) => { if (i === 1) d[2] = 10; return x + v; }), 13, "reduce reads live values");
	same([1, 2, 3].reduceRight((x, v) => x + "" + v), "321", "reduceRight");
	const e = [3, 1, 2];
	e.sort((x, y) => { e.length = 0; return x - y; });
	same(e, [1, 2, 3], "sort writes back after truncation");
	const f = [1, 2, 3, 4, 5, 6];
	same([f.find(v => { f.length = 1; return v === undefined; }), f.length], [null, 1], "find visits missing as undefined");
}
{
	same(holes([1, , 3].concat([, 5])), [1, "hole", 3, "hole", 5], "concat keeps holes");
	same([, 1].indexOf(undefined), -1, "indexOf skips holes");
	same([, 1].includes(undefined), true, "includes sees holes");
	same([NaN].includes(NaN), true, "includes NaN");
	same([NaN].indexOf(NaN), -1, "indexOf NaN");
	same([1.5 + 1.5, 4].indexOf(3), 0, "indexOf int stored as double");
	Array.prototype[0] = "first";
	try { same([[, 1].indexOf("first"), [,].some(x => x === "first")], [0, true], "first index on the prototype"); } finally { delete Array.prototype[0]; }
	const powers = [];
	for (let k = 2, i = 0; i < 31; i++, k *= 2) powers[k] = i;
	same([powers.length, powers[1 << 20], Object.keys(powers).length], [2 ** 31 + 1, 19, 31], "powers of two stay sparse");
	same([0.5, -0, 7].indexOf(0), 1, "indexOf negative zero");
	const big = Array.from({ length: 100 }, (_, i) => i * 3);
	same([big.indexOf(99), big.indexOf(297), big.indexOf(298), big.lastIndexOf(0), big.includes(150)], [33, 99, -1, 0, true], "indexOf over blocks");
	same([1n, 2n, 10n ** 30n].indexOf(10n ** 30n), 2, "indexOf bigint");
	same(["ab", "abc"].indexOf("a" + "bc"), 1, "indexOf string");
	Array.prototype[1] = "proto";
	try {
		same([0, , 2].includes("proto"), true, "hole reads through prototype");
		same([0, , 2].indexOf("proto"), 1, "indexOf reads through prototype");
		same([0, , 2].slice(), [0, "proto", 2], "slice reads through prototype");
		same([0, , 2].reverse(), [2, "proto", 0], "reverse reads through prototype");
		const s = [0, , 2]; s.shift();
		same(s, ["proto", 2], "shift reads through prototype");
	} finally { delete Array.prototype[1]; }
}
{
	const a = [1, 2, 3, 4, 5];
	same([a.splice(1, 2), a], [[2, 3], [1, 4, 5]], "splice remove");
	same([a.splice(1, 0, 7, 8, 9), a], [[], [1, 7, 8, 9, 4, 5]], "splice insert");
	same([a.splice(-2, 1, "x"), a], [[4], [1, 7, 8, 9, "x", 5]], "splice replace");
	same([a.splice(2), a], [[8, 9, "x", 5], [1, 7]], "splice tail");
	same([a.splice(), a], [[], [1, 7]], "splice nothing");
	same([a.unshift(5, 6), a], [4, [5, 6, 1, 7]], "unshift");
	same([a.shift(), a.shift(), a], [5, 6, [1, 7]], "shift");
	same([1, 2, 3, 4, 5].copyWithin(0, 3), [4, 5, 3, 4, 5], "copyWithin");
	same([1, 2, 3, 4, 5].copyWithin(1, 0, 3), [1, 1, 2, 3, 5], "copyWithin overlap");
	same([1, 2, 3].fill(0, 1, -1), [1, 0, 3], "fill");
	same([1, [2, [3, [4]]]].flat(Infinity), [1, 2, 3, 4], "flat");
	same([1, 2].flatMap(x => [x, [x]]), [1, [1], 2, [2]], "flatMap");
	same([1, 2, 3].with(-1, 9), [1, 2, 9], "with");
	same([3, 1, 2].toSorted(), [1, 2, 3], "toSorted");
	same(holes([1, , 2].toReversed()), [2, undefined, 1], "toReversed fills holes");
	same([1, 2, 3].toSpliced(1, 1, 8, 9), [1, 8, 9, 3], "toSpliced");
	same([1, [2, 3], null, undefined, "x"].join("-"), "1-2,3---x", "join");
	const cyclic = [1]; cyclic.push(cyclic, 2);
	same(cyclic.join(), "1,,2", "join cycle");
	same([5, 6].at(-1), 6, "at");
	const queue = [];
	let total = 0;
	for (let i = 0; i < 5000; i++) { queue.push(i, i); total += queue.shift(); }
	same([queue.length, total, queue[0], queue[4999]], [5000, 6247500, 2500, 4999], "queue");
}
{
	class Sub extends Array { sum() { return this.reduce((a, b) => a + b, 0); } }
	const s = Sub.from([1, 2, 3]);
	same([s instanceof Sub, s.map(x => x * 2) instanceof Sub, s.filter(x => x > 1).sum(), s.length], [true, true, 5, 3], "subclass species");
	same(Sub.of(7).length, 1, "subclass of");
	const plain = [1, 2, 3];
	plain.constructor = { [Symbol.species]: function (n) { this.tag = "custom"; this.length = n; } };
	same(plain.map(x => x).tag, "custom", "own constructor species");
	const original = Object.getOwnPropertyDescriptor(Array, Symbol.species);
	Object.defineProperty(Array, Symbol.species, { configurable: true, get() { return Sub; } });
	same([1].slice() instanceof Sub, true, "patched Array species");
	Object.defineProperty(Array, Symbol.species, original);
	same([1].slice() instanceof Sub, false, "restored Array species");
	const ctor = Array.prototype.constructor;
	Array.prototype.constructor = Sub;
	same([1].slice() instanceof Sub, true, "patched prototype constructor");
	Array.prototype.constructor = ctor;
}
{
	let seed = 12345;
	const random = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x7fffffff;
	const insertion = (a, less) => { const r = a.slice(); for (let i = 1; i < r.length; i++) { const v = r[i]; let j = i; for (; j > 0 && less(v, r[j - 1]); j--) r[j] = r[j - 1]; r[j] = v; } return r; };
	const text = (x, y) => String(x) < String(y);
	for (const n of [0, 1, 2, 3, 10, 31, 32, 33, 64, 100, 300]) {
		const ints = Array.from({ length: n }, () => Math.floor((random() - 0.5) * 10 ** Math.floor(random() * 10)));
		const doubles = ints.map(x => x / 8);
		const strings = ints.map(x => "k" + x);
		const wide = ints.map(x => (x & 1 ? "\u0394" : "z") + x);
		const mixed = ints.map((x, i) => i % 3 === 0 ? x : i % 3 === 1 ? "" + x : x / 8);
		same(ints.slice().sort(), insertion(ints, text), "default sort ints " + n);
		same(doubles.slice().sort(), insertion(doubles, text), "default sort doubles " + n);
		same(strings.slice().sort(), insertion(strings, text), "default sort strings " + n);
		same(wide.slice().sort(), insertion(wide, text), "default sort wide strings " + n);
		same(mixed.slice().sort(), insertion(mixed, text), "default sort mixed " + n);
		same(ints.slice().sort((a, b) => a - b), insertion(ints, (a, b) => a < b), "numeric ascending " + n);
		same(ints.slice().sort((a, b) => b - a), insertion(ints, (a, b) => a > b), "numeric descending " + n);
		same(doubles.slice().sort((a, b) => a - b), insertion(doubles, (a, b) => a < b), "double ascending " + n);
		const records = ints.map((x, i) => ({ k: x % 7, i }));
		same(records.slice().sort((a, b) => a.k - b.k), insertion(records, (a, b) => a.k < b.k), "stable sort " + n);
	}
	same([3, undefined, 1, , 2].sort().length, 5, "sort keeps length");
	same(holes([3, undefined, 1, , 2].sort()), [1, 2, 3, undefined, "hole"], "sort undefined then holes");
	same([0, -0, 0, -0].sort((a, b) => a - b).map(x => Object.is(x, -0)), [false, true, false, true], "negative zero is stable");
	same([5, "10", 1].sort((a, b) => a - b), [1, 5, "10"], "numeric comparator with strings");
	same([true, "b", null, 3].sort(), [3, "b", null, true], "sort converts to strings");
	throws(TypeError, () => [1, 2].sort(null), "bad comparator");
	const boom = [3, 2, 1];
	throws(RangeError, () => boom.sort(() => { throw new RangeError("x"); }), "comparator throws");
	same(boom, [3, 2, 1], "unchanged after throw");
}
{
	const like = { length: 3, 0: "a", 2: "c" };
	same(Array.prototype.map.call(like, x => x + x), ["aa", null, "cc"], "map array-like");
	same(Array.prototype.push.call(like, "d"), 4, "push array-like");
	same(like, { 0: "a", 2: "c", 3: "d", length: 4 }, "array-like result");
	same(Array.from({ length: 3 }, (_, i) => i * i), [0, 1, 4], "from array-like");
	same(Array.from("h\u{1F600}i"), ["h", "\u{1F600}", "i"], "from string");
	same(Array.from(new Set([1, 1, 2])), [1, 2], "from set");
	const frozen = Object.freeze([1, 2, 3]);
	throws(TypeError, () => frozen.push(4), "push frozen");
	throws(TypeError, () => frozen.pop(), "pop frozen");
	throws(TypeError, () => frozen.shift(), "shift frozen");
	throws(TypeError, () => frozen.sort(), "sort frozen");
	throws(TypeError, () => frozen.fill(0), "fill frozen");
	throws(TypeError, () => frozen.reverse(), "reverse frozen");
	same(frozen, [1, 2, 3], "frozen unchanged");
	const sealed = Object.seal([1, 2]);
	throws(TypeError, () => sealed.push(3), "push sealed");
	sealed.reverse();
	same(sealed, [2, 1], "reverse sealed");
	const fixed = [1, 2]; Object.defineProperty(fixed, "length", { writable: false });
	throws(TypeError, () => fixed.push(3), "push fixed length");
	throws(TypeError, () => fixed.pop(), "pop fixed length");
	throws(TypeError, () => fixed.unshift(3), "unshift fixed length");
	throws(RangeError, () => new Array(-1), "negative length");
	const sparse = []; sparse[4000000000] = 1;
	same([sparse.length, sparse.indexOf(1, 3999999990)], [4000000001, 4000000000], "sparse");
}
if (failures) throw new Error(failures + " failures");
console.log("ok");
