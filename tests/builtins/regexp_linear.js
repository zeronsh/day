const fill = (unit, n) => unit.repeat(n / unit.length);
const size = 60000;
const texts = { a: fill("a", size), mix: fill("ab c=", size), lines: fill("a\n", size), wide: fill("a\u0416", size), quoted: '"' + fill("a\\", size) };
const patterns = [
  /a*[\s\S]*Q/, /(a*)[\s\S]+Q/, /.*[\s\S]*Q/, /a{3,}[^]{5,}Q/, /a.*b.*Q/, /(a.*)(b.*)Q/, /a.*b[^Q]*Q/, /.*b.*?Q/, /(?:[^Q]+)+Q/,
  /(?:a|ab)*Q/, /(?:\w+\s?)*Q/, /(?:a{2,}|b)*Q/, /(?=.*Q)a/, /(?!.*b.*Q)Q/, /"(?:[^"\\]|\\.)*"/, /[\p{L}\s]*[^]*Q/u, /a.*\u0416.*Q/u,
];
for (const p of patterns) {
  const found = [];
  for (const k in texts) found.push(p.test(texts[k]), p.test(texts[k] + "ba bbaQ"));
  console.log(String(p), found.join(" "));
}
const short = ["aabQ", "abaabbQ", "xaaabcccccQ", "a\nb\nQ", "\u0416a\ud83d\ude00aQ", "aaQbbQ"];
for (const p of patterns) console.log(String(p), JSON.stringify(short.map((s) => p.exec(s))));
