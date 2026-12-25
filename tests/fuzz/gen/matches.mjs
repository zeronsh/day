import { program } from "./patterns.mjs";

const SPACES = ["\t", "\v", "\f", " ", "\u00a0", "\u1680", "\u2000", "\u2005", "\u200a", "\u202f", "\u205f", "\u3000", "\ufeff", "\n", "\r", "\u2028", "\u2029"];
const NEAR_SPACES = ["\u0085", "\u180e", "\u200b", "\u1fff", "\u2027", "\u202a", "\u2fff", "\u3001", "\ufefe"];
const NARROW = ["a", "b", "c", "A", "B", "1", "2", "_", "K", "s", ".", "-", "é", "ß", "ÿ", "µ"];
const LETTERS = ["Ж", "ж", "я", "中", "文", "ſ", "\u212a", "Ā", "ā", "İ", "ı", "ς", "σ", "ẞ", "Ÿ", "μ", "\uac00", "\uffff", "\u0100"];
const PAIRS = ["\u{1f600}", "\u{1f601}", "\u{1d4b3}", "\u{10400}", "\u{10428}", "\u{10000}", "\u{10ffff}"];
const HALVES = ["\ud83d", "\ude00", "\ude01", "\ud801", "\udc00", "\udc28", "\ud800", "\udfff"];
const RUNS = ["a", "ab", " ", "ж", "1", "\u3000", "\u2028", "\u{1f600}", "中", "\n", "ab ", "жa", "a\u3000", "\ude00", "\ud83d"];
const LENGTHS = [0, 1, 2, 3, 7, 8, 9, 15, 16, 17, 31, 32, 33, 64, 70, 130];
const NAMES = ["n", "m", "é", "ж"];

const CLASSES = ["\\d", "\\w", "\\s", "\\s", "\\s", "\\D", "\\W", "\\S", ".", "[^]", "[abc]", "[^ab]", "[a-zа-я]", "[^\\w]", "[ЖA-Z]", "[\\s\\d]", "[\\s\\d]", "[^\\n]", "[^\\s]", "[^\\s\\d]", "[ĀA]", "[^ж]", "[а-я]", "[^а-я]", "[\\s,]", "[^\\S\\n]", "[\\sж]",
  "[\\u1680\\u3000]", "[\\u2000-\\u200a]", "[\\u2028\\u2029\\n\\r]", "[^\\u2028\\u2029\\n\\r]", "[\\u0100-\\u0101\\u0416\\u0436\\u4e2d\\u6587]", "[a\\u0100-\\u0200\\u0300-\\u0400\\u0430-\\u0440\\u4e00-\\u9fff]", "[^\\u0101\\u0430-\\u0436\\u3000\\u4e00-\\u4e2d]", "[\\ud83d]", "[\\ude00]", "[\\ud800-\\udbff]", "[\\udc00-\\udfff]", "[^\\ud800-\\udfff]", "[\\ud83d\\ude00]", "[\\u0000-\\uffff]"];
const POINTS = ["[\u{1f600}-\u{1f64f}]", "[^\u{1f600}]", "[a\u{1f600}ж]", "[\\u{10000}-\\u{10ffff}]", "[^\\u{10400}-\\u{1044f}]", "[\\u{10400}-\\u{10427}]", "\\p{L}", "\\P{L}", "\\p{Lu}", "\\p{Ll}", "\\p{Zs}", "\\P{White_Space}", "\\p{White_Space}", "\\p{Emoji_Presentation}", "[\\p{L}\\p{N}_]", "[^\\p{L}\\s]", "\\p{Script=Cyrillic}", "\\p{Any}"];
const SETS = ["[\\w--[a-c]]", "[\\p{L}&&[а-яa-c]]", "[\\s--[\\n ]]", "[\\q{ab|ж|\u{1f600}a}\\s]", "[\\q{\\u3000\\u3000|a}]", "[^\\p{L}--\\p{Lu}]", "[[a-z]&&[^b]]", "[\\p{RGI_Emoji}--\\q{\u{1f600}}]", "[\\S&&[^ж]]", "[\\p{Emoji}&&\\p{Lu}]"];

const spelled = (c) => (/[\w éßÿµ]/.test(c) || c > "\u00ff" && !/[\s\ud800-\udfff]/.test(c) ? c : c.length > 1 ? c : `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`);

function text(r, limit) {
  const pools = r.pick([[NARROW], [NARROW, SPACES.slice(0, 5)], [NARROW, LETTERS], [NARROW, SPACES], [NARROW, SPACES, NEAR_SPACES], [LETTERS, PAIRS], [PAIRS, HALVES], [NARROW, PAIRS, HALVES], [NARROW, LETTERS, SPACES, PAIRS, HALVES]]);
  const length = r.pick(LENGTHS.filter((n) => n <= limit)), run = r.pick([0, 0.3, 0.8, 0.95]), one = r.pick(RUNS);
  let out = "";
  while (out.length < length) out += r.chance(run) ? one : r.pick(r.pick(pools));
  return r.chance(0.3) ? out + r.pick(r.pick(pools)) : out;
}

function pattern(r) {
  const flags = r.some(["d", "g", "i", "m", "s", "y"], 0.18).join("") + r.pick(["", "", "u", "u", "v"]);
  const points = /[uv]/.test(flags), names = [];
  let groups = 0, runs = 0, nested = false;
  const literal = () => r.pick(r.pick([NARROW, NARROW, LETTERS, SPACES, PAIRS, HALVES]));
  const spell = (c) => (c === "." || c === "-" && !points ? `\\${c}` : spelled(c));
  const one = () => r.weighted([
    [5, () => r.pick(CLASSES)],
    [points ? 3 : 0, () => r.pick(POINTS)],
    [flags.includes("v") ? 4 : 0, () => r.pick(SETS)],
    [4, () => { const c = spell(literal()); return c.length === 2 && c[0] !== "\\" && !points ? `(?:${c})` : c; }],
    [0.5, () => `(?:${spell(literal())}${spell(literal())})`],
  ])();
  const count = () => (runs++ > 2 ? "" : r.pick(["*", "+", "+", "?", "*?", "+?", "??", "{2}", "{1,3}", "{2,}", "{0,17}", "{9,}?"]));
  const look = (body) => `(${r.pick(["?=", "?!", "?<=", "?<=", "?<!"])}${body})`;
  const reference = () => (names.length && r.chance(0.5) ? `\\k<${r.pick(names)}>` : `\\${r.range(1, groups)}(?:)`);
  const group = (depth) => {
    const kind = r.pick(["", "", "?:", "name", "?i:", "?s-i:", "?m:"]);
    if (kind === "" || kind === "name" && names.length === NAMES.length) return (groups++, `(${alternatives(depth - 1)})`);
    if (kind !== "name") return `(${kind}${alternatives(depth - 1)})`;
    const name = NAMES[names.length];
    names.push(name);
    groups++;
    return `(?<${name}>${alternatives(depth - 1)})`;
  };
  const term = (depth) => r.weighted([
    [8, () => one() + (r.chance(0.45) ? count() : "")],
    [1.5, () => look(one())],
    [1.2, () => r.pick(["^", "$", "\\b", "\\B"])],
    [depth ? 1 : 0, () => look(alternatives(depth - 1))],
    [depth ? 2.5 : 0, () => { const body = group(depth); if (!r.chance(0.35)) return body; nested = true; return body + r.pick(["*", "+", "?", "+?", "{2}", "{1,3}"]); }],
    [groups ? 1.2 : 0, reference],
  ])();
  const sequence = (depth) => r.list(r.pick([1, 1, 2, 2, 3, 4]), () => term(depth)).join("");
  const alternatives = (depth) => r.list(r.pick([1, 1, 1, 2, 3]), () => sequence(depth)).join("|");
  const source = r.weighted([
    [2, one], [2, () => one() + count()], [2, () => look(one()) + (r.chance(0.5) ? term(0) : "")],
    [1, () => `^${sequence(0)}`], [1, () => `${one()}${count()}${one()}`], [6, () => alternatives(2)],
  ])();
  return { source, flags, inputs: r.list(5, () => text(r, nested ? 17 : 130)), at: r.pick([0, 0, 0, 1, 2, 3, 5, 16]) };
}

export const matches = (r) => program(r.list(10, () => pattern(r)));
