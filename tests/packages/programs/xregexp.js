const XRegExp = require("xregexp/xregexp-all.js");

module.exports = function () {
  const date = XRegExp(`(?<year>  [0-9]{4} ) -?  # year
    (?<month> [0-9]{2} ) -?  # month
    (?<day>   [0-9]{2} )     # day`, "x");
  const text = Array.from({ length: 800 }, (_, i) => `e${i} 20${10 + (i % 80)}-0${1 + (i % 9)}-1${i % 10} ünïcödé Ελληνικά`).join("\n");
  show("named", XRegExp.exec(text, date).groups);
  show("replace", XRegExp.replace(text, date, "$<day>/$<month>/$<year>", "all"));
  show("callback", XRegExp.replace("2020-01-02", date, (...args) => { const g = args.at(-1); return g.year * 1 + 1 + g.month; }));
  show("unicode", [XRegExp.match(text, XRegExp("\\p{Greek}+", "A"), "all").length, XRegExp("^\\p{L}+$").test("ünïcödé"), XRegExp("^\\P{L}+$").test("123"), XRegExp("\\p{Uppercase_Letter}", "A").test("Ω")]);
  show("chain", XRegExp.matchChain(text, [/2012.*/, XRegExp("\\d\\d$|\\p{L}{4}")]).slice(0, 4));
  show("recursive", [XRegExp.matchRecursive("(t((e))s)t()(ing)", "\\(", "\\)", "g"), XRegExp.matchRecursive("...{1}.\\{{function(x,y){return {y:x}}}", "{", "}", "g", { valueNames: ["literal", null, "value", null], escapeChar: "\\" })]);
  try { XRegExp.matchRecursive("((a)", "\\(", "\\)", "g"); } catch (e) { show("unbalanced", e.message); }
  const time = XRegExp.build("(?x)^ {{hours}} ({{minutes}}) $", { hours: XRegExp.build("{{h12}} : | {{h24}}", { h12: /1[0-2]|0?[1-9]/, h24: /2[0-3]|[01][0-9]/ }), minutes: /^[0-5][0-9]$/ });
  show("build", [time.source, time.test("10:59"), XRegExp.exec("10:59", time).groups.minutes, time.test("10:75")]);
  show("tools", [XRegExp.split("a1b2c", /(\d)/), XRegExp.union(["a+b*c", /(dogs)\1/, /(cats)\1/], "i").source, XRegExp.escape("Hi. <a>[1]"), XRegExp.isRegExp(/a/), XRegExp.forEach("1a2345", /\d/, function (m, i) { if (i % 2) (this.r ??= []).push(+m[0]); }) === undefined]);
  XRegExp.addToken(/\\a/, () => "\\x07", { scope: "all" });
  show("token", [XRegExp("\\a[\\a\\n]+").test("\x07\n\x07"), XRegExp("(?i)abc").test("ABC"), XRegExp("a.b", "s").test("a\nb"), XRegExp("(?<n>.)\\k<n>").test("aa")]);
  for (const bad of ["(?<1a>x)", "\\k<no>", "(?z)", "\\p{Nope}"]) try { XRegExp(bad); show("bad", "accepted"); } catch (e) { show("bad", e.message); }
};
