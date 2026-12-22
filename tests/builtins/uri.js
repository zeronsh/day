const out = typeof print === "undefined" ? console.log : print;
const show = (label, f) => {
  let r;
  try { r = f(); } catch (e) { r = "throws " + e.name; }
  out(label + ": " + JSON.stringify(r));
};
const ascii = Array.from({ length: 256 }, (_, i) => String.fromCharCode(i)).join("");
for (const f of [encodeURI, encodeURIComponent, escape]) {
  show(f.name + " latin1", () => f(ascii));
  show(f.name + " wide", () => f("a\u0100\u07ff\u0800\uffff\ud83d\ude00z"));
  show(f.name + " lone high", () => f("a\ud800"));
  show(f.name + " lone low", () => f("\udc00b"));
  show(f.name + " plain", () => f("abc") + f("") + f(12) + f(undefined));
  show(f.name + " meta", () => [f.name, f.length]);
}
const bad = ["%", "%4", "%zz", "%80", "%C0%80", "%C1%BF", "%E0%80%80", "%ED%A0%80", "%F4%90%80%80", "%F8%80%80%80%80", "%E2%82", "%E2%82x", "%E2%82%41", "%FF", "abc%"];
const good = ["%41%42", "%3B%2F%3F%3A%40%26%3D%2B%24%2C%23", "%3b", "%C3%A9", "%e2%82%ac", "%F0%9F%98%80", "x%00y", "%25", "\u65e5%41", "%EF%BF%BF", "%7F"];
for (const f of [decodeURI, decodeURIComponent, unescape]) {
  for (const t of bad.concat(good)) { show(f.name + " " + t, () => f(t)); }
  show(f.name + " meta", () => [f.name, f.length]);
}
for (const t of ["%u65e5", "%u65e", "%uD83D%uDE00", "%u", "%%41", "%4%41", "%u00zz%41", "%U0041"]) { show("unescape " + t, () => unescape(t)); }
show("symbol", () => encodeURI(Symbol()));
show("roundtrip", () => { const s = ascii + "\u65e5\ud83d\ude00"; return decodeURIComponent(encodeURIComponent(s)) === s && unescape(escape(s)) === s && decodeURI(encodeURI(s)) === s; });
