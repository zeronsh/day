let failures = 0;
const match = (m) => m && [[...m], m.index, m.input, m.groups && { ...m.groups }, m.indices && [[...m.indices], m.indices.groups && { ...m.indices.groups }]];
class Sub extends RegExp {}
const makers = {
	pristine: (s, f) => new RegExp(s, f),
	expando: (s, f) => Object.assign(new RegExp(s, f), { extra: 1 }),
	subclass: (s, f) => new Sub(s, f),
	overridden: (s, f) => { const r = new RegExp(s, f); r.exec = function (x) { return RegExp.prototype.exec.call(this, x); }; return r; },
};
const operations = {
	exec: (r, s) => [match(r.exec(s)), r.lastIndex, match(r.exec(s)), r.lastIndex],
	test: (r, s) => [r.test(s), r.lastIndex, r.test(s), r.lastIndex],
	match: (r, s) => { r.lastIndex = 1; const m = s.match(r); return [r.global ? m : match(m), r.lastIndex]; },
	matchAll: (r, s) => r.global ? [[...s.matchAll(r)].map(match), r.lastIndex] : [...r[Symbol.matchAll](s)].map(match),
	search: (r, s) => { r.lastIndex = 1; return [s.search(r), r.lastIndex]; },
	replaceText: (r, s) => { r.lastIndex = 1; return [s.replace(r, "[$&|$1|$2|$`|$'|$$|$<n>|$01|$10|$0|$]"), r.lastIndex]; },
	replaceCall: (r, s) => { r.lastIndex = 1; return [s.replace(r, (...a) => JSON.stringify(a)), r.lastIndex]; },
	split: (r, s) => { r.lastIndex = 1; return [s.split(r), s.split(r, 2), s.split(r, 0), s.split(r, -1).length, r.lastIndex]; },
};
const patterns = [
	"a", "", "b*", "(a)(b)?", "(?<n>a)|(?<m>b)", "(?<n>\\w)(\\w)?", "x*?", "$", "^", "\\b", "(?=a)", "(?<=a)b", "[^]", ".", "\\s+", "(,)", "z",
	"(a)(b)(c)(d)?(e)?(f)?(g)?(h)?(i)?(j)?(k)?", "\\ud83d", "😀", "é|(ü)",
];
const subjects = ["", "a", "aab", "abcabc", "a,b,,c", "one two  t", "\u{1F600}a\u{1F600}", "naïve é ü", "a\nb"];
const long = "b".repeat(70) + "a" + "c".repeat(70);
const flagSets = ["", "g", "y", "gy", "i", "gu", "dg", "gi"];
let compared = 0, digest = 0;
for (const p of patterns) for (const f of flagSets) for (const [name, op] of Object.entries(operations)) for (const s of name.startsWith("replace") ? subjects : [...subjects, long]) {
	const expected = JSON.stringify(op(makers.pristine(p, f), s));
	for (let i = 0; i < expected.length; i++) digest = (digest * 31 + expected.charCodeAt(i)) | 0;
	for (const kind of ["expando", "subclass", "overridden"]) {
		if (compared++ % 4 !== 0) continue;
		const actual = JSON.stringify(op(makers[kind](p, f), s));
		if (actual !== expected && failures++ < 10) console.log("FAIL", `/${p}/${f}`, name, kind, JSON.stringify(s), "\n  actual  ", actual, "\n  expected", expected);
	}
}
console.log("digest", digest);

if (failures) throw new Error(failures + " failures");
