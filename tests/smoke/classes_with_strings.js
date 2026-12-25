const face = "\u{1f600}", keycap = "1\ufe0f\u20e3", family = "\u{1f469}\u200d\u{1f469}\u200d\u{1f467}";
const told = (m) => (m ? m.index + ":" + [...m[0]].map((c) => c.codePointAt(0).toString(16)).join(" ") : "-");
const show = (source, flags, ...texts) => {
  let out;
  try {
    const re = new RegExp(source, flags), all = new RegExp(source, flags + "g");
    out = texts.map((s) => told(re.exec(s)) + "," + [...s.matchAll(all)].length + "," + s.search(re) + "," + s.split(re).length);
  } catch (e) { out = [e.name]; }
  console.log(source.replace(/[^ -~]/gu, (c) => "<" + c.codePointAt(0).toString(16) + ">"), flags, out.join(" | "));
};
const many = "bdfhjlnprtvxz";
const texts = [face + face, face + "b", "x" + face + face, "b" + face, "-- " + face, "\u017f" + face, "\ud83d" + face, face[1] + face, "-".repeat(40) + face + face];
for (const body of [
  "\\p{Emoji_Keycap_Sequence}K\u017f\\q{ab|" + face + "|b}", "\\q{1b|ab|2b|3b|4b|5b|6b|7b|8b|9b|0b|*b|#b}ks" + face, "\\p{Emoji_Keycap_Sequence}ks\\q{ab}" + face,
  many + face, many + "\u0100" + face, many + "\u0100\u0102" + face, many + "\u0100\u0102\u0104" + face, many + "\u0100-\uffff" + face, many + "\\u{10000}-\\u{10ffff}", many + "\ud83d" + face, many + "\ude00" + face,
  many + "\\q{" + keycap + "|" + face + face + "}" + face, "[" + many + face + "]--[bd]", "[" + many + face + "]&&[bd" + face + "]", "\\p{RGI_Emoji}--\\q{" + face + "}", "\\p{RGI_Emoji}&&[" + many + face + "]",
]) for (const flags of ["u", "iu", "v", "iv"]) {
  const strings = /\\q|RGI|Keycap|--|&&/.test(body);
  if (strings && flags.includes("u")) continue;
  for (const tail of ["", "{2}", "+?", "*?b", "|zz"]) show("[" + body + "]" + tail, flags, ...texts);
  show("(?<=[" + body + "]{1,2}?)[" + body + "]", flags, ...texts);
  show("(?<![" + body + "])[" + body + "]", flags, ...texts);
  if (!strings) show("[^" + body + "]", flags, ...texts, "\u{1f601}" + face);
}
show("^[\\p{RGI_Emoji}--\\q{" + keycap + "}]+$", "v", family + face, family + keycap, face + family);
