const cases = [
	["(?<=(xab|b|xcb))$", "", ["xcb"]],
	["(?<=(\\w){3})def", "", ["abcdef"]],
	["(?<=\\$)\\d+(?!\\d*\\.)", "g", ["cost $12.50 or $99"]],
	["(?<!^|,)x", "g", ["x,xx,ax"]],
	["(?<=a{2,}?)b", "", ["ab", "aab"]],
	["(?:abc|abd|ab|b)", "g", ["abdabcabb"]],
	["\\b(?:in|int|interface|if|import)\\b", "g", ["int interface in imports if"]],
	["(?:a|(b)|cd)+?d", "", ["abcdd", "bd"]],
	["(z)((a+)?(b+)?(c))*", "", ["zaacbbbcac"]],
	["(?:(a)|b)*", "", ["ab", "ba"]],
	["(?:a?)*?b", "", ["aab"]],
	["(?:a*)*c", "", ["aaac", "aaa"]],
	["(?=(a+))a*b\\1", "", ["baaabac"]],
	["(.*?)a(?!(a+)b\\2c)\\2(.*)", "", ["baaabaac"]],
	["(\\2a)(\\1)", "", ["aaa"]],
	["\\k<n>(?<n>a)", "", ["aa"]],
	["(.)\\1", "gi", ["aAbBc", "éÉ"]],
	["(?:ab){3,20}c", "", ["ababc", "abababababc"]],
	["(?:a{0,3}b?){12,40}c", "", ["aaabaaabaaabaaabaaabc"]],
	["a{2,3}?a", "", ["aa", "aaaa"]],
	["\"[^\"\\\\]*(?:\\\\.[^\"\\\\]*)*\"", "g", ['say "a\\"b" and "c"']],
	["[\\w.]+@[\\w.]+\\.\\w+", "g", ["x a.b@c.d.com, @ y@z.w"]],
	["\\w{3,}@", "g", ["ab@ abcd@ x"]],
	["\\w+?ing\\b", "g", ["singing ringer king"]],
	[".*foo", "g", ["a foo b foo\nno\nfoo!"]],
	[".*?,", "g", ["a,bb,,c"]],
	["σ*?ÿ", "", ["\ud83d\ude00ÿ", "σσÿ"]],
	["^.$", "", ["\n", "a", "\u2028"]],
	["^.$", "s", ["\n", "\u2028"]],
	["^\\w+$", "gm", ["one\ntwo three\r\nfour\u2028five"]],
	["$", "gm", ["a\nb"]],
	["\\s+$|^\\s+", "g", ["  mid dle \t\n"]],
	["[^]", "g", ["a\n"]],
	["[]|a", "", ["ba"]],
	["k", "iu", ["\u212a"]],
	["k", "i", ["\u212a"]],
	["[^k]", "iu", ["\u212aK"]],
	["\\w", "iu", ["\u017f"]],
	["\\u00df", "iu", ["\u1e9e"]],
	["[а-я]+", "gi", ["Съешь ещё булок, abc"]],
	["булок", "", ["ещё этих мягких французских булок"]],
	["ФРАНЦУЗСКИХ", "i", ["ещё этих мягких французских булок"]],
	["\\p{L}+", "gu", ["Съешь ещё 𐐀𐐨 булок, abc 中文"]],
	["^[^x]$", "u", ["😀", "\ud83d"]],
	["^[^x]$", "", ["😀", "\ud83d"]],
	["\\ud83d", "u", ["😀", "\ud83d"]],
	["\\ud83d", "", ["😀"]],
	["😀{2}", "u", ["😀😀"]],
	[".*😀", "u", ["a😀b😀c"]],
	["[😀-😂]+?x", "u", ["😀😁😂x"]],
	["^\\p{RGI_Emoji}$", "v", ["👩‍👩‍👧", "🇺🇸", "1️⃣", "👍🏽", "a"]],
	["[\\q{abc|ab|a}b]+", "gv", ["abcabaab"]],
	["[\\p{L}--[a-z]]+", "gv", ["abcDEfÉ"]],
	["[\\w&&[^\\d_]]+", "gv", ["ab_12cd"]],
	["[^\\P{Lu}]", "iv", ["a", "1"]],
	["x{0}y|x{3}", "", ["xxxy", "xxx"]],
	["(?:)", "g", ["ab"]],
	["abcdefghijklmnopqrstuvwxyz", "i", ["..ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyZ", "abcdefghijklmnopqrstuvwxy"]],
	["(https?):\\/\\/([^\\/\\s]+)(\\/[^\\s?#]*)?(\\?[^\\s#]*)?(#\\S*)?", "", ["see http://a.b/c/d?e=f#g ok", "https://x"]],
];
const show = (m) => m && [m.index, ...m];
for (const [source, flags, subjects] of cases) {
	for (const subject of subjects) {
		for (const text of [subject, subject + "\u0416"]) {
			const found = [];
			const re = new RegExp(source, flags.includes("g") ? flags : flags + "g");
			for (const m of text.matchAll(re)) found.push(show(m));
			const sticky = new RegExp(source, flags.replace("g", "") + "y");
			sticky.lastIndex = 1;
			console.log(JSON.stringify([source, flags, text, found, re.test(text), show(sticky.exec(text))]));
		}
	}
}

const long = "ab".repeat(200000);
console.log(/^(?:(a)|ab|b)*$/.test(long), /^(?:a|b)*$/.exec(long)[0].length, /(?:a|b)*?$/.exec(long).index);
