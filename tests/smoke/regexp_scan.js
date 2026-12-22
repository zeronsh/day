{
  const seen = [];
  const re = /(b)(c)?/g, s = "abcab";
  if (re.exec(s)) seen.push(re.lastIndex, RegExp.$1, RegExp.$2, RegExp["$`"]);
  if (!re.exec(s)) seen.push("no"); else seen.push(re.lastIndex, RegExp.$2 === "", RegExp.lastMatch);
  if (re.exec(s) === null) seen.push("null", re.lastIndex);
  re.exec(s);
  seen.push(re.lastIndex, RegExp.lastMatch);
  re.lastIndex = 4;
  if (s.match(re)) seen.push(re.lastIndex, RegExp.lastMatch, RegExp.leftContext);
  if (s.match(/z/g) == null) seen.push("none", RegExp.lastMatch);
  if (s.match(/c/) !== null) seen.push(RegExp.rightContext);
  if (s.match(/b/y) === undefined) seen.push("never");
  while (re.exec(s) !== null) seen.push(re.lastIndex);
  const inner = ["x", "b"].map(re.exec, re);
  if (["x", "b"].map(re.exec, re)) seen.push(inner.length, Array.isArray(inner[1]), inner[1] && inner[1].index);
  if (["b"].some(RegExp.prototype.exec, /b/)) seen.push("some");
  const kept = re.exec(s) || re.exec(s);
  seen.push(Array.isArray(kept), !!/a/.exec("a"), !/a/.exec("b"), /a/.exec("a") ? 1 : 2, typeof /a/.exec("a"), void /a/.exec("a"));
  class Loud extends RegExp { exec(t) { seen.push("exec " + t); return super.exec(t); } }
  if ("q".match(new Loud("q"))) seen.push("loud");
  const frozen = Object.freeze(/a/g);
  try { if (frozen.exec("a")) seen.push("wrong"); } catch (e) { seen.push(e.name); }
  const sticky = /a/y;
  sticky.lastIndex = 1;
  if (sticky.exec("ba")) seen.push(sticky.lastIndex);
  if (!sticky.exec("ba")) seen.push(sticky.lastIndex);
  console.log(seen.join("|"));
  const show = (re, ...texts) => console.log(String(re), texts.map((t) => JSON.stringify([t.search(re), t.replace(re, "<$&>"), t.replace(re, "-"), t.match(re)])).join(" "));
  show(/(^|[^\\])"x/g, '"x\\"xa"x', 'a\\"x');
  show(/^\s*|\s*$/g, "  a b  ", "a", "", "   ");
  show(/\s*$/, "a  b", "a  ", "");
  show(/$/g, "abc", "");
  show(/(?:^|\s+)ba(?:\s+|$)/, "ba", "aba", "a  ba ", "bab");
  show(/(^a|b)+c/, "abc", "xabc", "aac", "bbc");
  show(/(?:^a)?b/g, "abab", "ab");
  show(/(?:^a)*b|^c/g, "aabc", "cab");
  show(/(?=^)a|c/g, "aac", "ca");
  show(/(?!^)a|c/g, "aac", "ca");
  show(/(?:^|,)(?:$|x)/g, ",x,", "", "x,");
  show(/(^)?\1b/g, "ab", "b");
  show(/^a|^b/g, "ba", "ab", "cab");
  show(/(?:x|^)$/m, "a\n", "x", "");
  show(/(?:\u{1F600}|^b)x*$/u, "a\u{1F600}xx", "bx", "ab");
  show(/\s*$/g, "\u3042 \u3044 ");
  show(/(^|[^\\])"\u3042/g, '\u3042"\u3042\\"\u3042');
}
{
  const show = (re, ...texts) => console.log(String(re), texts.map((t) => JSON.stringify([t.search(re), t.replace(re, "<$&>"), t.match(re)])).join(" "));
  show(/^a|(?!^)b/, "xb", "ab", "b");
  show(/^\s+|a\s+$/g, "a ", " a", "ba  ");
  show(/^x|(?:ab)c|d(?:ef)/g, "zabc", "zdef", "xdef");
  show(/^x|(?:a|bc)(?:d|ef)$/, "zad", "zbcef", "a");
}
