const out = typeof print === "undefined" ? console.log : print;
const show = (re, s) => {
  const m = re.exec(s);
  out(re.source.slice(0, 40), re.flags, m === null ? "null" : m.index + " " + m[0].length + " " + JSON.stringify(m.slice(1).map((x) => (x === undefined ? null : x.length > 12 ? x.length : x))));
};
const a = "a".repeat(22), ab = "ab".repeat(4000);

show(/(a+)+$/, a + "b");
show(/^(a*)*b$/, a);
show(/^(a|a)*$/, a + "b");
show(/^(a|aa)+$/, a + "b");
show(/^(?:(a)|(b)|a)*?c/, "ab".repeat(9) + "d");
show(/^(\w+\s?)*$/, a + "!");
show(/^(([\-.]|[_]+)?([a-z0-9]+))*(@){1}[a-z]+$/, a + "@@");
show(/^(([\-.]|[_]+)?([a-z0-9]+))*(@){1}[a-z]+$/, a + "@host");
show(/(?:(a*)b??)*?c/, "aaaab" + a + "bc");
show(/((a*)*b?)*c$/, "aaaaaabbcd" + "aabac");
show(/(?:a?){12}a{12}b/, "a".repeat(14));
show(/(?:a?){12}a{12}/, "a".repeat(14));
show(/(?:(a+)+b){3}/, "aabaaaaabaaaaaaacab");
show(/^(?:(?=(a+))a)*$/, a + "b");
show(/(?<=^(a+)+)b/, a.slice(4) + "cb");
show(/^(?:(\ud83d\ude00|.)+)+x$/u, "\ud83d\ude00".repeat(9) + "y");
show(/^(?:\u{1f600}*.?)*\ude00$/u, "\ud83d\ude00".repeat(9) + "\ude00");
show(/^.*a.*b.*c.*d$/, "abc".repeat(60));

show(/(?:a|b)*$/, ab);
show(/(?:(a)|(b))*$/, ab);
show(/^(?:a|b)*?$/, ab);
show(/(?:ab){4000}$/, ab);
show(/(?:){2147483647}b/, "ab");
show(/(?:\b|a){70000}/, "aab");
show(/(a?){70000}/, "aab");
show(/(a|b??){500,501}b/, "aab");
show(/(?:|(a)|(aaa)){100}$/, "aaaa");
show(/(?:(?:a?){1000}){1000}b/, "aab");
show(new RegExp("(".repeat(200) + "a" + ")*".repeat(200)), "aaa");
show(new RegExp("(a)?".repeat(500)), "aaa");
show(new RegExp("^(?:" + Array.from({ length: 2000 }, (_, i) => "w" + i).join("|") + ")$"), "w1999");
show(new RegExp("^(?:" + Array.from({ length: 300 }, (_, i) => "a".repeat(i) + "b").join("|") + ")$"), "a".repeat(299) + "b");
show(new RegExp(Array.from({ length: 300 }, (_, i) => `(?<n>a${i})\\k<n>`).join("|")), "a7a7a299a299");
show(new RegExp("(?:(?<n>x)|\\k<n>y)+" + "\\k<n>".repeat(50)), "xy" + "x".repeat(51));

const long = 200000;
show(/a[\s\S]*b/, "a".repeat(long));
show(/<!--[\s\S]*?-->/, "<!--".repeat(long / 4) + "-->");
show(/<!--[\s\S]*?-->/, "<!--".repeat(long / 4));
show(/^\s+|\s+$/, "x" + " ".repeat(long) + "x");
show(/^\s+|\s+$/, "x" + " ".repeat(long));
show(/\[[^\]]*\]\(/, "[".repeat(long) + "](");
show(/\[[^\]]*\]\(/, "[".repeat(long));
show(/x(\u0100{2,})y/, "x" + "\u0100".repeat(long) + "x\u0100\u0100y");
show(/(?:\u0100|x)\u0100{2,}y/, "\u0100".repeat(long) + "xy");

let edges = 0;
for (let i = 16300; i < 16420; i++) {
  if (/^x[^]*(b|\u0100)c/.test("x" + "a".repeat(400) + "b" + "a".repeat(i) + "bd")) edges++;
  if (/^x[^]*(b|\u0100)c/.test("x" + "a".repeat(400) + "\u0100" + "a".repeat(i >> 1) + "bd")) edges++;
}
out(edges);
{
  const re = new RegExp("^(?:(?:ab?|a)+)+(b)" + "(?:(?:cd|ce)*f?)".repeat(150) + "(g)");
  const m = re.exec("a".repeat(200000) + "bcdg");
  console.log(m.index, m[0].length, m[1], m[2]);
}
