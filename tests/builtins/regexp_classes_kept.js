const show = (...a) => print(a.map((x) => JSON.stringify(x)).join(" "));
const hit = (source, flags, text) => { const m = new RegExp(source, flags).exec(text); return m && [m.index, m[0]]; };
for (let round = 0; round < 3; round++) {
  for (const flags of ["u", "iu", "gimu", "v", "iv", ""]) {
    show(flags, hit("[\\p{L}_]+", flags, "12 éΩж_ 3"), hit("[^\\p{L}_]+", flags, "ab 12 éΩ"), hit("\\p{Lu}+", flags, "abÀÉc"), hit("\\P{Lu}+", flags, "ABab1C"), hit("[\\p{Lu}\\d]+", flags, "xyÀ1É2c"));
  }
  if (round === 1) for (let i = 0, keep = []; i < 4e5; i++) keep[i % 100] = { i };
}
for (const flags of ["", "i", "u", "iu"]) {
  const row = [];
  for (const s of ["[a-c-e]", "[--/]", "[%--]", "[+--]", "[a\\-z]", "[\\w-]", "[\\d-x]", "[^\\W]", "[\\s\\S]", "[^]", "[]", "[^\\s\\S]", "[k]", "[^k]", "[\\u0041-\\u0043]", "[\\x7f-\\x81]", "[^\\x00-\\x7f]", "[\\0-\\x7f]", "[ſ]", "[\\]]", "[S-Z]", ".", "\\s", "\\S", "\\D", "\\W", "\\w", "k", "é", "[é-ü]"]) {
    let hits = "";
    try { const r = new RegExp("^" + s + "$", flags); for (const c of ["a", "K", "k", "-", "/", "%", "z", "3", "x", "A", "D", "]", "\x7f", "\x80", "\u017f", "\u212a", "\n", "\u2028", " ", "\ufeff", "É", "\0", "\ud83d"]) hits += r.test(c) ? 1 : 0; } catch (e) { hits = e.name; }
    row.push(hits);
  }
  show(flags, row);
}
for (const s of ["\\2(a)", "(a)\\1\\2", "\\k<n>(?<n>a)", "\\k<n>", "[\\k](?<n>a)", "[b-a]", "[\\d-a]", "a{2,1}", "[z-", "(", "\\u{61}", "[\\u{61}]"]) for (const f of ["", "u"]) try { show(s, f, new RegExp(s, f).exec("aa\\k<n>\x02u{61}")); } catch (e) { show(s, f, e.name); }
const late = ["(x+x+)+y", "a|b|cd", "(?<q>z)\\k<q>"].map((s) => new RegExp(s, "g"));
for (let i = 0, keep = []; i < 4e5; i++) keep[i % 100] = [i];
show(late.map((r) => [r.test("xxxxy b zz"), r.lastIndex, r.source]));
const many = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta", "theta", "iota", "kappa", "lambda", "mu", "nu", "xi", "omicron", "pi", "rho", "sigma", "tau", "upsilon", "phi", "chi", "psi", "omega", "one", "two", "three"];
show("12 omega psi three".match(new RegExp("\\b(?:" + many.join("|") + ")\\b", "g")), "xyz".match(new RegExp(many.join("|") + "|")), "q".search(new RegExp(many.map((w) => w[0]).join("|") + "|[^a-z]")));
