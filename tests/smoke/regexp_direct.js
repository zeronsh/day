const out = typeof print === "function" ? print : console.log;
const units = "the quick\tbrown fox jumps over the lazy dog, twice: aaa bbb\u00e9\u00ff ";
const texts = ["the", "e", "aaa", "og, twice: aaa bbb", "zz", "\u00e9\u00ff"];
const shapes = [/e/, /[aeiou]/, /[^a-z]/, /\s/, /\s+/, /[aeiou]+/, /[^ ]+/, /\w+/, /./, /.+/, /[\u00e0-\u00ff]+/];
const plains = ["", "-", "&amp;", "0123456789abcdef", "0123456789abcdefg", "\u3042", "$&", "$$"];
let sum = 0;
const add = (x) => { const s = JSON.stringify(x); for (let i = 0; i < s.length; i++) sum = (Math.imul(sum, 31) + s.charCodeAt(i)) | 0; };
for (const flags of ["", "g", "y", "gy", "i", "gi", "gu"]) {
  for (const shape of [...shapes.map((r) => r.source), ...texts]) {
    for (const times of [0, 1, 2, 9]) {
      const s = units.repeat(times).slice(0, times === 1 ? 33 : undefined);
      for (const subject of [s, s + "\u3042" + s]) {
        const re = new RegExp(shape, flags);
        for (const plain of plains) add([subject.replace(re, plain), RegExp.lastMatch, RegExp.leftContext.length, re.lastIndex]);
        add([subject.match(re), subject.search(re), subject.split(re), re.lastIndex, re.test(subject), re.lastIndex]);
        add(subject.replace(re, (m, at) => m.length + at));
      }
    }
  }
  out(flags, sum);
}
const outer = /[aeiou]/g, inner = /\w(\w)/g;
out("banana bread".replace(outer, (m, i) => "banana".replace(inner, (n, c) => c + i) + "abc".replace(outer, "_")));
out("one two three".split(/ /).map((w) => w.replace(/[a-z]/, "#")).join("|"));
let evil = 0;
const same = /a/g;
out("banana".replace(same, () => { evil++; same.compile("n", "g"); return "banana".replace(same, "<>"); }), evil, same.source);
const many = new RegExp("(" + "()".repeat(9000) + "a)", "g");
out("xxa".repeat(20).replace(many, "b").length, "xxa".repeat(20).match(many).length, "xxa".repeat(3).split(many).length);
const long = "plain words here, no address; ".repeat(9);
for (const tail of ["", "me@example.org", "\u3042", "\u3042me@example.org", "FOO bar", "fo"]) {
  const s = long + tail;
  out([/\w+@\w+/, /.*foo/, /.*foo/i, /(?:\w+\s)*foo\b/i, /[a-z]+(?:@|#)\w/, /\w+(?=@)/, /(?<=@)\w+/, /(?:[a-z]+@)?org/, /\w+(?:@[a-z]+)+\.org/, /[^@]+\u3042/, /^.*@/, /\S+@|foo/i, /(?:^|\w+)@/]
    .map((re) => { const m = re.exec(s); return m ? m.index + ":" + m[0].length : "-"; }).join(" "));
}
