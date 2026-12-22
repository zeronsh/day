let failures = 0;
function same(actual, expected, label) {
	const a = JSON.stringify(actual), e = JSON.stringify(expected);
	if (a !== e) { failures++; console.log("FAIL", label, "\n  actual  ", a, "\n  expected", e); }
}
function throws(type, fn, label) {
	try { fn(); } catch (e) { if (e instanceof type) return; failures++; console.log("FAIL", label, "threw", String(e)); return; }
	failures++; console.log("FAIL", label, "did not throw");
}
class Sub extends RegExp {}
{
	const r = /a/g;
	same(Object.getOwnPropertyDescriptor(r, "lastIndex"), { value: 0, writable: true, enumerable: false, configurable: false }, "lastIndex descriptor");
	same([Object.keys(r), Reflect.ownKeys(r), delete Object.freeze(/a/).x], [[], ["lastIndex"], true], "own keys");
	Object.freeze(r);
	throws(TypeError, () => r.test("a"), "frozen lastIndex");
	throws(TypeError, () => "a".replace(r, ""), "frozen replace");
	same([Object.freeze(/a/).test("a"), "a".search(Object.freeze(/a/))], [true, 0], "frozen but stateless");
	const at = /a/g;
	at.lastIndex = { valueOf() { return 2; } };
	same([at.exec("aaaa").index, at.lastIndex], [2, 3], "lastIndex object");
	at.lastIndex = 2.9;
	same([at.test("aaaa"), at.lastIndex], [true, 3], "lastIndex fraction");
	at.lastIndex = -5;
	same([at.test("aaaa"), at.lastIndex], [true, 1], "lastIndex negative");
	at.lastIndex = Infinity;
	same([at.test("aaaa"), at.lastIndex], [false, 0], "lastIndex infinite");
	const plain = /a/;
	plain.lastIndex = 7;
	same([plain.test("a"), plain.lastIndex, plain.test("b"), plain.lastIndex], [true, 7, false, 7], "stateless keeps lastIndex");
}
{
	const literal = () => /x/g;
	const a = literal(), b = literal();
	a.lastIndex = 5; a.tag = 1;
	same([a === b, b.lastIndex, b.tag], [false, 0, undefined], "literals are fresh");
	const r = /ab+c/gi;
	same([RegExp(r) === r, new RegExp(r) === r, new RegExp(r).flags, new RegExp(r, "m").flags, new RegExp(r, "").source], [true, false, "gi", "m", "ab+c"], "constructor");
	same([RegExp(undefined).source, new RegExp(null).source, new RegExp(12).source, String(new RegExp("\n")), String(new RegExp("[/]/\\/")), String(RegExp("\\\n"))], ["(?:)", "null", "12", "/\\n/", "/[/]\\/\\//", "/\\n/"], "source");
	same([RegExp({ [Symbol.match]: true, source: "q", flags: "y" }).toString(), RegExp.prototype.toString.call({ source: "s", flags: "f" }), RegExp.prototype.toString()], ["/q/y", "/s/f", "/(?:)/"], "regexp-like");
	for (const f of ["gg", "x", "uv", "\u0131"]) throws(SyntaxError, () => new RegExp("", f), "flags " + f);
	for (const p of ["(", "[", "*", "(?<a>.)(?<a>.)", "\\"]) throws(SyntaxError, () => new RegExp(p), "pattern " + p);
	same([RegExp.prototype.global, RegExp.prototype.source, RegExp.prototype.flags], [undefined, "(?:)", ""], "prototype accessors");
	const getter = Object.getOwnPropertyDescriptor(RegExp.prototype, "sticky").get;
	throws(TypeError, () => getter.call({}), "accessor receiver");
	throws(TypeError, () => RegExp.prototype.exec.call({}, ""), "exec receiver");
	throws(TypeError, () => RegExp.prototype.test.call(1, ""), "test receiver");
	same(Object.getOwnPropertyDescriptor(RegExp.prototype, "flags").get.call({ global: 1, sticky: "y", hasIndices: true }), "dgy", "generic flags");
	same([new Sub("a", "g") instanceof Sub, new Sub("a").constructor === Sub, new Sub("a", "g").flags], [true, true, "g"], "subclass");
}
{
	const m = /(?<y>\d+)-(?<m>\d+)|(?<z>z)/d.exec("on 2024-05");
	same([Object.keys(m), Object.getPrototypeOf(m.groups), Object.keys(m.groups), m.groups.z, m.length], [["0", "1", "2", "3", "index", "input", "groups", "indices"], null, ["y", "m", "z"], undefined, 4], "match array");
	m.groups.y = 1; m.extra = 2; m.push("p"); m.index = 9;
	same([/(?<y>\d+)/.exec("7").groups.y, m.length, m[4], m.input, m.index, m.extra, m.indices[1]], ["7", 5, "p", "on 2024-05", 9, 2, [3, 7]], "match array stays usable");
	const groups = "", names = [];
	let wide = "";
	for (let i = 0; i < 40; i++) wide += `(?<g${i}>${i % 2 ? "a" : "b?"})`;
	const w = new RegExp(wide).exec("a".repeat(20));
	same([w.length, Object.keys(w.groups).length, w.groups.g39, w.groups.g38, w[1]], [41, 40, "a", "", ""], "many groups");
	same("a".repeat(20).replace(new RegExp(wide), "$<g1>$<g0>$39$40$41"), "a" + "" + "" + "a" + "1".replace("1", "") + w[4] + "1", "many groups in templates");
	same("a".repeat(20).replace(new RegExp(wide), (...a) => a.length + typeof a[43]), "43undefined".replace("43undefined", "44object"), "many replacer arguments");
}
{
	const log = [];
	const r = /./g;
	const out = "abc".replace(r, (c, i) => { log.push(r.lastIndex, i); r.lastIndex = 1; r.compile("zzz"); RegExp("q").test("q"); return c + c; });
	same([out, log, r.source], ["aabbcc", [0, 0, 1, 1, 1, 2].map((v, i) => i % 2 ? v : i ? 0 : 0), "zzz"], "replacer may change the regexp");
	throws(RangeError, () => "abc".replace(/b/, () => { throw new RangeError("x"); }), "throwing replacer");
	same(["abc".replace(/b/, () => undefined), "abc".replace(/b/, () => 5), "abc".replace(/b/, null)], ["aundefinedc", "a5c", "anullc"], "replacement conversion");
	same(["aaa".replaceAll(/a/g, "b"), "a.a".replaceAll(".", "$&$&"), "xx".replaceAll("", "$`-")], ["bbb", "a..a", "-xx-xxx-".replace("-xx-xxx-", "-xx-xxx-")], "replaceAll");
	throws(TypeError, () => "a".replaceAll(/a/, ""), "replaceAll needs g");
	throws(TypeError, () => "a".matchAll(/a/), "matchAll needs g");
	const big = "ab".repeat(5000);
	same([big.replace(/a/g, "xyz").length, big.match(/b/g).length, big.split(/a/).length, big.replace(/[ab]/g, "\u{1F600}").length], [20000, 5000, 5001, 20000], "large");
	const wideText = "\u4e00,\u4e01,x";
	same([wideText.split(/,/), wideText.replace(/x/, "é"), "é".replace(/é/, "\u4e00"), wideText.match(/x/)[0]], [["一", "丁", "x"], "一,丁,é", "一", "x"], "two-byte text");
}
{
	const custom = { [Symbol.match]: (s) => "m" + s, [Symbol.replace]: (s, r) => "r" + s + r, [Symbol.search]: (s) => "s" + s, [Symbol.split]: (s, l) => "p" + s + l, [Symbol.matchAll]: (s) => "a" + s };
	same(["x".match(custom), "x".replace(custom, 1), "x".search(custom), "x".split(custom, 2), "x".split(custom)], ["mx", "rx1", "sx", "px2", "pxundefined"], "custom protocol objects");
	same(["a+b".match("+b".slice(1)).index, "abc".match().index, "abc".search("c"), [..."a.b.".matchAll(".")].length, "null".match(null)[0]], [2, 0, 2, 4, "null"], "string arguments");
	const exec = RegExp.prototype.exec, calls = [];
	RegExp.prototype.exec = function (s) { calls.push(s); return exec.call(this, s); };
	same(["ab".replace(/b/, "c"), /a/.test("a"), "ab".match(/b/)[0], "a-b".split(/-/), calls.length], ["ac", true, "b", ["a", "b"], 6], "patched exec is observed");
	RegExp.prototype.exec = exec;
	const replace = RegExp.prototype[Symbol.replace];
	RegExp.prototype[Symbol.replace] = () => "patched";
	same("a".replace(/a/, "b"), "patched", "patched Symbol.replace is observed");
	RegExp.prototype[Symbol.replace] = replace;
	RegExp.prototype.extension = 1;
	same(["aa".replace(/a/g, "b"), /a/.extension], ["bb", 1], "extended prototype");
	delete RegExp.prototype.extension;
	const own = /a/;
	own[Symbol.replace] = () => "own";
	same(["a".replace(own, "b"), "a".replace(/a/, "b")], ["own", "b"], "own Symbol.replace");
	Object.setPrototypeOf(own, null);
	same([own instanceof RegExp, RegExp.prototype.exec.call(own, "a")[0]], [false, "a"], "null prototype");
	const species = Object.getOwnPropertyDescriptor(RegExp, Symbol.species);
	let made = 0;
	Object.defineProperty(RegExp, Symbol.species, { configurable: true, get() { made++; return Sub; } });
	same(["a-b".split(/-/), [..."ab".matchAll(/./g)].length, made], [["a", "b"], 2, 2], "patched species");
	Object.defineProperty(RegExp, Symbol.species, species);
}
{
	const it = "a1b2".matchAll(/[a-z](\d)/g);
	const proto = Object.getPrototypeOf(it);
	same([proto[Symbol.toStringTag], it[Symbol.iterator]() === it, it.next().value[1], it.next().done, it.next(), it.next()], ["RegExp String Iterator", true, "1", false, { value: undefined, done: true }, { value: undefined, done: true }], "matchAll iterator");
	throws(TypeError, () => proto.next.call({}), "iterator receiver");
	const source = /a/g;
	source.lastIndex = 1;
	const later = "aaa".matchAll(source);
	source.lastIndex = 0;
	same([...later].length, 2, "matchAll copies lastIndex");
}
{
	/(\d+)-(\w)?/.exec("x 12-a y");
	same([RegExp.$1, RegExp.$2, RegExp.$3, RegExp.lastMatch, RegExp["$&"], RegExp.lastParen, RegExp.leftContext, RegExp.rightContext, RegExp.input, RegExp.$_], ["12", "a", "", "12-a", "12-a", "a", "x ", " y", "x 12-a y", "x 12-a y"], "legacy statics");
	/nope/.test("zzz");
	same(RegExp.$1, "12", "failed match keeps statics");
	RegExp.input = 5;
	same([RegExp.input, RegExp.$1], ["5", "12"], "legacy input setter");
	"q7w8".replace(/([a-z])(\d)/g, "");
	same([RegExp.$1, RegExp.$2, RegExp.leftContext], ["w", "8", "q7"], "statics after replace");
	const r = /a/g;
	r.lastIndex = 3;
	same([r.compile("b", "i") === r, r.source, r.flags, r.lastIndex, r.test("B")], [true, "b", "i", 0, true], "compile");
	throws(TypeError, () => r.compile(/a/, "g"), "compile with regexp and flags");
	throws(SyntaxError, () => r.compile("("), "compile error");
	same(r.source, "b", "failed compile keeps the pattern");
}
same([/(?<=(\w){3})def/.exec("abcdef"), /(?<=(?:(a)|b){2})c/.exec("abc"), /(?<=(?:(a)|b){2})c/.exec("bac")].map((m) => m[1]), ["a", "a", undefined], "captures repeated in a lookbehind");
if (RegExp.escape) {
	same([RegExp.escape("a.b"), RegExp.escape("1a"), RegExp.escape("$x-y z/"), RegExp.escape("\n\t\u2028\ud800"), RegExp.escape("é_😀"), RegExp.escape("")], ["\\x61\\.b", "\\x31a", "\\$x\\x2dy\\x20z\\/", "\\n\\t\\u2028\\ud800", "é_😀", ""], "escape");
	throws(TypeError, () => RegExp.escape(1), "escape needs a string");
}
if (failures) throw new Error(failures + " failures");
console.log("ok");
