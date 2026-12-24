const out = [];
const say = (name, v) => out.push(name + ": " + JSON.stringify(v));
const rope = (a, b) => a + b;
const long = "abcdefghijklmnopqrstuvwxyz0123456789";
const slice = (long + long).slice(5, 60);
const joined = rope(long, long);
const wide = "\u0416\u0417" + long + "\u{1f600}" + long;

for (const s of [long, slice, joined, wide, wide.slice(3), ""]) {
  say("exec", /([d-h]+)(x)?(\d+)?/.exec(s));
  say("test", /[5-9]{3}/.test(s));
  say("match", s.match(/(z)(\d)|(q)/));
  say("all", s.match(/[aeiou]/g));
  say("replace", s.replace(/[aeiou]+/g, "<$&>"));
  say("called", s.replace(/([aeiou])(.)/g, (m, a, b, at) => b + a + at));
  say("plain", s.replace(/k/, "_"));
  say("missed", s.replace(/#/g, "_") === s);
}

for (const flags of ["", "g", "y", "gy", "u", "gu", "yu"]) {
  const re = new RegExp("[a-c]", flags);
  const seen = [];
  for (const at of [0, 2, 3, 36, 99, -4]) {
    re.lastIndex = at;
    const m = re.exec("abc\u{1f600}xyzabc");
    seen.push([m && m[0], m && m.index, re.lastIndex]);
    re.lastIndex = at;
    seen.push([re.test("zzabc"), re.lastIndex]);
  }
  say(flags, seen);
}

const many = n => new RegExp("(?:" + Array.from({ length: n }, (_, k) => "(" + String.fromCharCode(97 + k % 26) + (k / 26 | 0) + ")").join("|") + ")");
for (const n of [1, 3, 4, 5, 7, 8, 9, 13, 30, 50]) {
  for (const k of [0, 1, 4, 5, 8, 9, n - 1]) {
    if (k >= n) continue;
    const m = many(n).exec("--" + String.fromCharCode(97 + k % 26) + (k / 26 | 0));
    say(n + "/" + k, [m.length, m.index, m.map((v, i) => v === undefined ? "" : i + v).join("")]);
    const call = [];
    ("--" + m[0]).replace(many(n), (...a) => { call.push(a.length, a.findIndex((v, i) => i > 0 && v !== undefined)); return ""; });
    say("called " + n + "/" + k, call);
  }
}

say("bounded", ["aaab", "aaaab", "b", "aaaaaaaaaaaaaaaaaaaaab"].map(s => [/^a{1,3}b/.test(s), /a{0,4}ab/.exec(s), /a{2,15}?b/.exec(s)]));
say("groups back", /^(?:(a+)(b)?)+c$/.exec("aabaaabac"));
say("groups undone", /(?:(a)|(ab))(?:(c)|(bcd))(d*)/.exec("abcd"));
say("group in look", /(?=(a+))a*b\1/.exec("baaabac"));
say("empty group", /(a*)*/.exec("b"));
say("empty again", /(z)((a+)?(b+)?(c))*/.exec("zaacbbbcac"));
say("behind", /(?<=(\d+)(\d+))$/.exec("1053"));

const heavy = /^(?:a|a)*$/;
say("heavy", [heavy.test("a".repeat(18) + "b"), heavy.test("a".repeat(18))]);
const spent = /^(?:x+x+)+y/;
for (let i = 0; i < 40; i++) spent.test("xxxxxxxxxx");
say("spent", [spent.test("xxxxxxxxxxy"), spent.test("xxxxxxxxxx"), /(b+)$/.exec("abbb")]);

const twice = /[a-z]/g;
say("nested", "abc".replace(twice, m => m + (/(\d)|(b)/.exec("x" + m) || [""]).length + twice.lastIndex));
say("last", [RegExp.$1, RegExp.lastMatch, RegExp["$`"]]);
say("set joins", [/[\w$\u00aa-\u00ff\u0100-\u024f]+/.exec("-\u00e9t\u00e9$1")[0], /[^\W\d_]+/.exec("12_ab3")[0], /[\p{Lu}$\p{Nd}_a]+/u.exec("zz9$Aa_z")[0]]);
console.log(out.join("\n"));
