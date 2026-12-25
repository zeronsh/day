const each = (n, f) => Array.from({ length: n }, (_, i) => f(i)).join("");
const at = (i) => 0x1000 + (i * 7919) % 40000;
const near = (i) => String.fromCodePoint(at(i));
const far = (i) => `\\u{${(0x10000 + (i * 7919) % 900000).toString(16)}}`;
const n = 14000;
const forms = {
  chars: [`[${each(n, near)}]`, ["", "i", "u", "iu", "v"]],
  falling: [`[${each(n, (i) => String.fromCodePoint(60000 - i * 2))}]`, ["", "iu"]],
  escaped: [`[^${each(n, (i) => "\\u" + at(i).toString(16))}]`, ["", "u"]],
  ranges: [`[${each(n, (i) => near(i) + "-" + String.fromCodePoint(at(i) + (i % 5)))}]`, ["", "iu"]],
  astral: [`[${each(n, far)}]`, ["u", "iu", "v"]],
  nested: [`[${each(n, (i) => `[${near(i)}${near(i + 9)}]`)}]`, ["v", "iv"]],
  less: [`[[${each(n, near)}]--[${each(n >> 1, near)}]]`, ["v"]],
  shared: [`[[${each(n, near)}]&&[${each(n >> 1, near)}]]`, ["v"]],
  choices: [each(n, (i) => near(i) + "|") + "a", ["", "u", "iu"]],
  strings: [`[${each(500, (i) => `\\q{a${i % 400}b|${String.fromCharCode(0x4e00 + ((i * 7919) % 20000))}}`)}]`, ["v", "iv"]],
};
for (const [name, [source, flags]] of Object.entries(forms)) {
  for (const f of flags) {
    const re = new RegExp(source, f);
    let [hits, digest] = [0, 7];
    for (let c = 0; c < 65536; c += 7) {
      if (re.test(String.fromCharCode(c))) { hits++; digest = (digest * 31 + c) % 1000000007; }
    }
    const others = ["\u{10000}", "\u{1eef}", "\u{54321}", "a7b", "A399B", "a400b"].map((s) => (re.test(s) ? 1 : 0)).join("");
    console.log(name, f || "-", hits, digest, others);
  }
}
