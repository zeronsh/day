const seen = [];
const show = (m) => m === null ? "null" : m.map((x) => x === undefined ? "-" : `${x.length}:${x}`).join("|") + `@${m.index}/${m.length}`;
const pads = ["", "a", "abcdefghijklmno", "abcdefghijklmnop", "abcdefghijklmnopqrstuvwxyz0123456789abcdefghijklmnopqrstuvwxyz"];
const marks = ["", "\u00e9", "\u4e2d", "\u{1f600}"];
for (let n = 0; n <= 12; n++) {
  const source = Array.from({ length: n }, (_, i) => ["(\\w*)", "(x)?", "(.)", "(\\d+|)"][i % 4]).join(",?");
  for (const flags of ["", "d", "g", "u"]) {
    const re = new RegExp(`<${source}>.*`, flags);
    for (const pad of pads) {
      for (const mark of marks) {
        re.lastIndex = 0;
        const parts = Array.from({ length: n }, (_, i) => [pad, i % 8 === 1 ? "x" : "", mark || "z", "12"][i % 4]);
        const text = `${mark}<${parts.join(",")}>${pad}${mark}`;
        const m = re.exec(text);
        seen.push(show(m));
        if (m === null) continue;
        if (flags === "d") seen.push(m.indices.map((x) => x === undefined ? "-" : x.join("~")).join(" "));
        for (let i = 0; i < 9; i++) m.push(i);
        m.extra = n;
        seen.push(show(m.slice(0, n + 1)), m.length, m.extra, m.input === text);
        seen.push(text.replace(re, (...all) => all.slice(0, n + 1).map((x) => x === undefined ? 0 : x.length).join(".")));
      }
    }
  }
}
const named = /(?<year>\d{4})-(?<month>\d\d)-(?<day>\d\d)T(?<rest>.*?)(?<none>!)?$/;
for (const tail of ["", "1", "12:34:56.789 and a good deal more", "\u4e2d", "!"]) {
  const m = named.exec(`at 2024-03-17T${tail}`);
  seen.push(JSON.stringify(m.groups), Object.keys(m.groups).length, m.groups.none, Object.getPrototypeOf(m.groups));
}
let total = 0;
for (const x of seen) for (const c of String(x)) total = (total * 31 + c.codePointAt(0)) >>> 0;
console.log(seen.length, total);
for (let i = 0; i < seen.length; i += 211) console.log(String(seen[i]));
console.log(seen.slice(-8).map(String).join("\n"));
