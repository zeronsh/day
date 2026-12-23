let wrong = 0, checked = 0;
const cases = [
  [/#/, "#"], [/#(\w)/, "#k"], [/#+/, "##"], [/k#/, "k#"], [/K#/i, "k#"], [/k..#/, "kxy#"], [/#\d$/, "#7"], [/\u0101/, "\u0101"], [/\u0101./u, "\u0101z"], [/[#~]/, "~"],
];
for (const [pattern, text] of cases) {
  for (const filler of [".", "\u0416"]) {
    const ends = pattern.source.endsWith("$");
    for (let before = 0; before < 700; before = before < 330 ? before + 1 : before + 37) {
      for (const after of ends ? [0] : [0, 1, 63, 300]) {
        const s = filler.repeat(before) + text + filler.repeat(after);
        checked++;
        if (s.search(pattern) !== before) wrong++;
        for (let i = 0; i < 2; i++) if (pattern.exec(s)?.index !== before || !pattern.test(s)) wrong++;
      }
      if (pattern.test(filler.repeat(before))) wrong++;
    }
    const twice = text + filler.repeat(500) + text;
    if (!ends && twice.replace(new RegExp(pattern.source, pattern.flags + "g"), "").length !== 500) wrong++;
  }
}
console.log(checked, wrong);
for (const s of ["now. ".repeat(900), "\u0101 " + "now. ".repeat(900)]) {
  console.log(s.search(/now\. $/), s.search(/\w+$/), s.search(/\W+$/), s.search(/(\s*)$/), s.search(/^now|w\. $/), s.replace(/\s+$/, "").length);
}
