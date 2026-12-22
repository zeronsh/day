const log = (...a) => console.log(a.map((x) => (typeof x === "string" ? x : JSON.stringify(x))).join("|"));
const s = "Hello, World"; log(s.length, s[0], s.at(-1), s.charAt(99), s.charCodeAt(1), s.codePointAt(0), s.indexOf("o"), s.lastIndexOf("o"), s.indexOf("o", 5), s.includes("World"), s.startsWith("Hell"), s.endsWith("d"));
log(s.slice(-5), s.slice(1, -1), s.substring(5, 2), s.substr(-3, 2), s.toUpperCase(), s.toLowerCase(), " \t x \n".trim(), " x ".trimStart(), " x ".trimEnd());
log("a-b-c".split("-"), "abc".split(""), "a,b,c".split(",", 2), "".split(","), "abc".split(), "a1b2c".split(/\d/), "a1b".split(/(\d)/)); log("x".padStart(3, "ab"), "x".padEnd(4, "ab"), "ab".repeat(3), "a".concat("b", 1), "aXbX".replace("X", "$&$&"), "aXbX".replaceAll("X", (m, i) => i), "abc".replace("b", "[$`|$'|$$]"));
log("a" < "B", "a".localeCompare("b"), "é".normalize("NFD").length, "ß".toUpperCase(), "İ".toLowerCase().length, "ΑΣ".toLowerCase()); log("😀".length, [..."a😀b"].length, "😀".codePointAt(0), String.fromCodePoint(128512) === "😀", "\u{1F600}" === "😀", "😀".charCodeAt(1), "\ud83d".isWellFormed(), "a\ud83d".toWellFormed().charCodeAt(1));
log(`a${1 + 1}b${"c"}`, `multi
line`, String.raw`\n${1}`, ((st, ...v) => st.raw.join("#") + v.join())`x\t${1}y${2}`, "\x41\u0042\103\0".length, 'q"q', "tab\tq"); let r = ""; for (let i = 0; i < 1000; i++) r += i; log(r.length, r.slice(500, 510), r.charAt(1234)); let u = ""; for (let i = 0; i < 300; i++) u += String.fromCharCode(i); log(u.length, u.charCodeAt(299), u.indexOf("\u0101"));
log(String(null), String([1, [2, 3]]), String({}), String(Symbol("d")), `${[1, 2]}`, "" + -0, (25).toString(2), (255).toString(16), (0.5).toString(2)); log("abcdef".substring(2), "abc".search("c"), "%41".length, encodeURIComponent("é &/"), encodeURI("é &/"), decodeURIComponent("%C3%A9"), escape("é "), unescape("%E9")); log("1" + 2 + 3, 1 + 2 + "3", "b" > "a", "a" === "a", "ab" === "a" + "b"); const big = "xy".repeat(5000); const cat = big + big; log(cat.length, cat.slice(9998, 10002), cat === big + big, (cat + "z") === (cat + "y"), cat.indexOf("yx", 9999));
{
  let wrong = 0;
  for (let n = 1; n < 50; n++) for (let at = 0; at < n; at++) {
    const plain = "a".repeat(at), rest = "b".repeat(n - at - 1);
    if ((plain + "\xe9" + rest).normalize("NFD") !== plain + "e\u0301" + rest) wrong++;
    if (JSON.parse(JSON.stringify(plain + "\xe9" + rest)) !== plain + "\xe9" + rest) wrong++;
  }
  console.log("one accent at every position", wrong);
}
