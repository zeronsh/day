const bodies = [
	'[^"\\\\]|\\\\.', '\\\\.|[^"\\\\]', "a|b|cd", "a|(b)|c", "(a)|b", "a|ab", "a|b?", "a|(?=b)b", "a|(?!a)[^]", "[^\\u6771]|\\u6771(a)?",
	"\\w|\\s+|-", "a|\\b-", "[ab]|c[ab]", "[^c]|c(?!c)", ".|\\n", "a|b*c",
];
const tails = ["", '"', "a", "$", "b\\b", "(?=c)", "c*d", "[^]", "\\u6771"];
const subjects = ["", "aab", 'ab\\"c"d', "abcdcab", "a-b c", "\u6771a\u6771b\u4eac", "aaaa\nb", "\\\\\\", "\u{1F600}ab\u{1F600}", "ccab", "x".repeat(40) + 'a"' + "\u4eac".repeat(20) + '"a'];
let digest = 0, count = 0;
const add = (value) => { const s = JSON.stringify(value); count++; for (let i = 0; i < s.length; i++) digest = (digest * 31 + s.charCodeAt(i)) | 0; };
for (const body of bodies) for (const loop of ["*", "+", "*?", "+?", "{2,}"]) for (const tail of tails) for (const flags of ["g", "u", "iy"]) {
	const re = new RegExp(`(?:${body})${loop}${tail}`, flags);
	for (const s of subjects) {
		re.lastIndex = 0;
		add(re.exec(s));
		add(s.replace(re, "<$&>"));
	}
}
console.log(count, digest);
const literal = /"(?:[^"\\]|\\.)*"/g;
console.log('x "a\\"b" "" "c\\\\" "open'.match(literal));
console.log(/^(?:a|(b))*$/.exec("ba"), /^(?:(b)|a)+$/.exec("aab"), /(?:a|b)*?b/.exec("aabb")[0]);
for (const last of ["\u4eac", "z", "\u00e9"]) for (let n = 0; n < 20; n++) {
	const s = "\u6771".repeat(n % 3) + "a ".repeat(n) + last + "tail";
	if (s.search(/[z\u00e9\u4eac]/) !== n % 3 + 2 * n) throw new Error("search " + n);
	if (/^[^z\u00e9\u4eac]*/.exec(s)[0].length !== n % 3 + 2 * n) throw new Error("span " + n);
}
