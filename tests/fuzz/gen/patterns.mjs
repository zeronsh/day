const PLAIN = ["a", "b", "c", "A", "B", "1", "_", " ", "-"];
const LATIN = ["é", "É", "ß", "µ", "ÿ", "\n", "\r"];
const WIDE = ["k", "K", "\u212a", "s", "\u017f", "\u01c5", "\u01c4", "\u03c3", "\u03c2", "\u03a3", "\u0130", "\u0131", "\u1e9e", "\u0390", "\u1fd3", "漢", "\u2028", "\ufeff"];
const ASTRAL = ["\u{1f600}", "\u{10400}", "\u{10428}", "\u{1f1e6}\u{1f1e7}", "\ud83d", "\ude00", "\ud801", "\udc00", "1\ufe0f\u20e3"];
const NAMES = ["n", "m", "$", "\u00e9", "_x"];
const PROPERTIES = ["L", "Lu", "Ll", "N", "P", "ASCII", "Any", "Script=Greek", "sc=Latin", "scx=Han", "ASCII_Hex_Digit", "White_Space", "Emoji", "Uppercase", "Cased", "ID_Start", "Cn"];
const STRINGS = ["RGI_Emoji", "Emoji_Keycap_Sequence", "RGI_Emoji_Flag_Sequence", "Basic_Emoji"];

const sum = (list) => list.join("");

export function pattern(r) {
  const flags = r.some(["d", "g", "m", "s", "y"], 0.2).join("") + (r.chance(0.35) ? "i" : "") + r.pick(["", "", "u", "v"]);
  const unicode = /[uv]/.test(flags), sets = flags.includes("v");
  const alphabet = [...PLAIN.slice(0, r.range(1, PLAIN.length))];
  if (r.chance(0.3)) alphabet.push(...r.some(LATIN));
  if (r.chance(0.3)) alphabet.push(...r.some(WIDE));
  if (r.chance(unicode ? 0.4 : 0.15)) alphabet.push(...r.some(ASTRAL));
  const names = [];
  let groups = 0, budget = r.range(2, 18);
  const total = r.range(0, 4);

  const literal = (text, inside) => sum(Array.from(text, (c) => {
    const n = c.codePointAt(0);
    if (r.chance(0.12)) {
      if (n < 256 && r.chance(0.5)) return `\\x${n.toString(16).padStart(2, "0")}`;
      if (n < 65536) return `\\u${n.toString(16).padStart(4, "0")}`;
      if (unicode) return `\\u{${n.toString(16)}}`;
    }
    if (c === "\n") return "\\n";
    if (c === "\r") return "\\r";
    if (n === 0x2028) return "\\u2028";
    if (inside && c === "-") return unicode ? "\\-" : "\\x2d";
    return c;
  }));
  const single = () => {
    let c;
    do c = r.pick(alphabet); while ([...c].length > 1);
    return c;
  };
  const escape = () => {
    const c = r.pick(["\\d", "\\D", "\\w", "\\W", "\\s", "\\S"]);
    const like = { "\\d": "1", "\\D": "a", "\\w": "a", "\\W": "-", "\\s": " ", "\\S": "b" }[c];
    return [c, () => (r.chance(0.6) ? like : r.pick(alphabet))];
  };
  const property = () => {
    const name = r.pick(PROPERTIES), negated = r.chance(0.3);
    return [`\\${negated ? "P" : "p"}{${name}}`, () => r.pick(alphabet)];
  };
  const range = () => {
    const [a, b] = [single(), single()].sort((x, y) => x.codePointAt(0) - y.codePointAt(0));
    if (!unicode && (a.length > 1 || b.length > 1)) return [literal(a, true), () => a];
    return [`${literal(a, true)}-${literal(b, true)}`, () => r.pick([a, b])];
  };
  const member = () => r.weighted([
    [6, () => { const c = single(); return [literal(c, true), () => c]; }],
    [3, range],
    [2, escape],
    [unicode ? 1.5 : 0, property],
  ])();
  const strings = () => {
    const list = r.list(r.range(1, 3), () => sum(r.list(r.pick([0, 1, 1, 2, 2, 3]), () => r.pick(alphabet))));
    return [`\\q{${list.map((s) => literal(s, true)).join("|")}}`, () => r.pick(list), list.some((s) => [...s].length !== 1)];
  };
  const operand = (depth, plain) => r.weighted([
    [4, member],
    [depth > 0 ? 3 : 0, () => set(depth - 1, plain)],
    [plain ? 0 : 2, strings],
    [plain ? 0 : 0.5, () => [`\\p{${r.pick(STRINGS)}}`, () => r.pick(ASTRAL), true]],
  ])();
  const set = (depth, plain) => {
    const negated = r.chance(0.2), inner = plain || negated;
    const join = r.weighted([[4, ""], [2, "&&"], [2, "--"]]);
    const single = (o) => (/^\\?.-|^.-\\?.$/u.test(o[0]) || /[^\\]-/.test(o[0]) && o[0][0] !== "[" ? [`[${o[0]}]`, o[1], o[2]] : o);
    const parts = r.list(r.range(1, 3), () => operand(depth, inner)).map((o) => (join ? single(o) : o));
    return [`[${negated ? "^" : ""}${parts.map((p) => p[0]).join(join)}]`, () => r.pick(parts)[1](), parts.some((p) => p[2])];
  };
  const charClass = () => {
    if (sets) return set(2, false);
    const parts = r.list(r.range(0, 4), member);
    return [`[${r.chance(0.25) ? "^" : ""}${sum(parts.map((p) => p[0]))}]`, () => (parts.length ? r.pick(parts)[1]() : "")];
  };
  const quantifier = () => {
    const [text, lo, hi] = r.weighted([
      [4, () => ["*", 0, 4]], [4, () => ["+", 1, 4]], [4, () => ["?", 0, 1]],
      [2, () => { const a = r.range(0, 3), b = a + r.range(0, 3); return [`{${a},${b}}`, a, b]; }],
      [1, () => { const a = r.range(0, 4); return [`{${a}}`, a, a]; }],
      [1, () => { const a = r.range(0, 3); return [`{${a},}`, a, a + 2]; }],
    ])();
    return [text + (r.chance(0.35) ? "?" : ""), lo, hi];
  };
  const modifiers = () => {
    const on = r.some(["i", "m", "s"], 0.4), off = r.some(["i", "m", "s"], 0.3).filter((f) => !on.includes(f));
    if (!on.length && !off.length) return "?i:";
    return `?${on.join("")}${off.length ? "-" + off.join("") : ""}:`;
  };
  const group = (depth) => r.weighted([
    [4, () => { groups++; const b = alt(depth - 1); return [`(${b[0]})`, b[1]]; }],
    [3, () => { const b = alt(depth - 1); return [`(?:${b[0]})`, b[1]]; }],
    [1.5, () => {
      const free = NAMES.filter((n) => !names.includes(n));
      if (!free.length) return atom(0);
      const name = r.pick(free);
      names.push(name);
      groups++;
      if (r.chance(0.3)) {
        groups++;
        const a = alt(depth - 1), b = alt(depth - 1);
        return [`(?:(?<${name}>${a[0]})|(?<${name}>${b[0]}))`, () => r.pick([a, b])[1]()];
      }
      const b = alt(depth - 1);
      return [`(?<${name}>${b[0]})`, b[1]];
    }],
    [1, () => { const m = modifiers(), b = alt(depth - 1); return [`(${m}${b[0]})`, b[1]]; }],
  ])();
  const atom = (depth) => r.weighted([
    [8, () => { const c = r.pick(alphabet); return [[...c].length > 1 ? `(?:${literal(c)})` : literal(c), () => c]; }],
    [1.5, () => [".", () => r.pick(alphabet)]],
    [1.5, escape],
    [3, charClass],
    [unicode ? 1 : 0, property],
    [depth > 0 && budget > 0 ? 9 : 0, () => group(depth)],
  ])();
  const reference = () => {
    if (names.length && r.chance(0.4)) return `\\k<${r.pick(names)}>`;
    return groups + total ? `\\${r.range(1, unicode ? Math.max(1, groups) : groups + total)}(?:)` : "(?:)";
  };
  const term = (depth) => {
    budget--;
    return r.weighted([
      [14, () => {
        const [text, sample] = atom(depth);
        if (!r.chance(0.45)) return [text, sample];
        const [q, lo, hi] = quantifier();
        return [text + q, () => sum(r.list(r.range(lo, hi), sample))];
      }],
      [1.2, () => [r.pick(["^", "$", "\\b", "\\B"]), () => ""]],
      [depth > 0 ? 1.8 : 0, () => {
        const kind = r.pick(["?=", "?!", "?<=", "?<!"]), b = alt(depth - 1);
        const q = !unicode && kind.length === 2 && r.chance(0.2) ? quantifier()[0] : "";
        return [`(${kind}${b[0]})${q}`, () => (r.chance(0.3) ? b[1]() : "")];
      }],
      [groups || total ? 1.5 : 0.2, () => [reference(), () => ""]],
    ])();
  };
  const seq = (depth) => {
    const parts = r.list(r.weighted([[1, 0], [6, 1], [6, 2], [4, 3], [2, 4]]), () => term(depth));
    return [sum(parts.map((p) => p[0])), () => sum(parts.map((p) => p[1]()))];
  };
  const alt = (depth) => {
    const kids = r.list(r.weighted([[7, 1], [3, 2], [1.5, 3], [0.5, 6]]), () => seq(depth));
    return [kids.map((k) => k[0]).join("|"), () => r.pick(kids)[1]()];
  };

  const edged = () => {
    const [head, body, tail] = [seq(1), seq(2), seq(1)];
    const word = sum(r.list(r.range(0, 5), () => r.pick(alphabet)));
    const open = r.pick(["", "?:"]), first = r.chance(0.5);
    const text = r.pick([
      `(${open}^|${head[0]})${literal(word)}${body[0]}`, `${literal(word)}${body[0]}(${open}${tail[0]}|$)`,
      `(${open}^|${head[0]})${literal(word)}(${open}${tail[0]}|$)`, `^${head[0]}|${body[0]}${literal(word)}$`,
      `(${open}${head[0]}|^${literal(word)})${r.pick(["", "+", "*", "?"])}${body[0]}`,
    ]);
    return [text, () => (first ? "" : head[1]()) + word + body[1]() + tail[1]()];
  };
  const bare = () => {
    if (r.chance(0.5)) {
      const word = sum(r.list(r.pick([1, 2, 3, 5, 9, 30, 70]), () => r.pick(alphabet)));
      return [literal(word), () => word];
    }
    const [text, one] = r.pick([charClass, escape])();
    return r.chance(0.5) ? [text, one] : [`${text}+`, () => sum(r.list(r.range(1, 20), one))];
  };
  const [source, sample] = r.weighted([[3, edged], [1.5, bare], [6, () => alt(r.range(1, 4))]])();
  const noise = (n) => sum(r.list(r.range(0, n), () => r.pick(alphabet)));
  const mutate = (s) => {
    if (!s || r.chance(0.5)) return s;
    const i = r.int(s.length), c = s[i];
    return s.slice(0, i) + r.pick(["", c + c, r.pick(alphabet), c.toUpperCase(), c.toLowerCase()]) + s.slice(i + 1);
  };
  const inputs = r.list(4, () => {
    const [before, after, limit] = r.pick([[4, 3, 24], [4, 3, 24], [4, 3, 24], [40, 40, 150]]);
    return (noise(before) + mutate(sum(r.list(r.range(1, 2), sample))) + noise(after)).slice(0, limit);
  });
  return { source, flags, inputs, at: r.pick([0, 0, 0, 1, 2, 5]) };
}

const PRINT = `function U(s) { return JSON.stringify(s === undefined ? null : s); }
function X(m) { return m === null ? "null" : m.index + U(Array.from(m)) + (m.groups ? U(Object.entries(m.groups)) : "") + (m.indices ? U(Array.from(m.indices)) + (m.indices.groups ? U(Object.values(m.indices.groups)) : "") : ""); }
function G(m, i, s, g) { return typeof g === "object" || typeof s === "object" ? "o" : "<" + m + ">"; }
function C(p, f, at, list) {
  var re;
  try { re = new RegExp(p, f); } catch (e) { print(U(p) + f + " " + e.name); return; }
  for (var s of list) {
    var t = U(p) + f + " " + U(s) + "@" + at + " ";
    re.lastIndex = at;
    t += X(re.exec(s)) + " " + re.lastIndex;
    re.lastIndex = at;
    t += " " + re.test(s) + " " + re.lastIndex + " " + s.search(re);
    re.lastIndex = at;
    t += " " + U(s.replace(re, "[$&$1$<n>|$2]")) + " " + re.lastIndex + " " + U(s.replace(re, G)) + " " + U(s.split(re)) + " " + U(s.split(re, 2)) + " " + U(s.match(re));
    re.lastIndex = at;
    if (re.exec(s)) t += " yes" + re.lastIndex;
    if (re.exec(s) === null) t += " no" + re.lastIndex;
    re.lastIndex = at;
    t += !s.match(re) + " " + re.lastIndex + U(s.replace(re, "-")) + U(s.replace(re, "")) + U(s.replace(re, "0123456789abcdefg"));
    if (re.global) { re.lastIndex = at; t += " " + Array.from(s.matchAll(re), X).join(";"); }
    print(t);
  }
}
`;

const quote = (s) => JSON.stringify(s).replace(/[^\x20-\x7e]/g, (c) => `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`);
export const call = (c) => `C(${quote(c.source)}, ${quote(c.flags)}, ${c.at}, [${c.inputs.map(quote).join(", ")}]);`;
export const program = (cases) => PRINT + cases.map(call).join("\n") + "\n";
export const patterns = (r) => program(r.list(r.range(4, 12), () => pattern(r)));
