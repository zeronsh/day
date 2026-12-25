import { program } from "./patterns.mjs";

const NARROW = [..."abcdefghijklmnopqrstuvwxyzABKSZ0123456789_#*@!%~ ;", "é", "É", "ß", "ÿ", "µ", "Å", "å", "\u00a0", "×", "÷"];
const WIDE = [..."ĀāİıſŸΣσςΩωμẞǄǅǆЖжяᏀꭰᲐა中文٣가", "\u212a", "\u212b", "\u2126", "\u2028", "\u3000", "\ufeff", "\uffff", "\u1e9b", "\u0345", "\u1fbe", "\u1c80", "\ua64a"];
const FAR = ["\u{1f600}", "\u{1f601}", "\u{1f64f}", "\u{1f469}", "\u{1d4b3}", "\u{10400}", "\u{10428}", "\u{1e900}", "\u{1e922}", "\u{10000}", "\u{10ffff}", "\u{1f1e6}", "\u{e0067}"];
const HALVES = ["\ud83d", "\ude00", "\ud801", "\udc00", "\udfff"];
const JOINED = ["\u{1f469}\u200d\u{1f469}\u200d\u{1f467}", "\u{1f3f3}\ufe0f\u200d\u{1f308}", "1\ufe0f\u20e3", "#\ufe0f\u20e3", "\u{1f1e9}\u{1f1ea}", "\u{1f44d}\u{1f3fd}", "\u2764\ufe0f", "\u{1f3f4}\u{e0067}\u{e0062}\u{e0065}\u{e006e}\u{e0067}\u{e007f}"];
const WORDS = ["ab", "aB", "abc", "K1", "s\u017f", "ß", "жЖ", "\u{1f600}b", "b\u{1f600}", "\u{1f600}\u{1f601}", "\u3000a", "\u{10400}\u{10428}", "12", "", "\u212ab", "a\u0101"];
const STRINGS = [["RGI_Emoji", JOINED], ["Emoji_Keycap_Sequence", ["1\ufe0f\u20e3", "#\ufe0f\u20e3", "*\ufe0f\u20e3"]], ["Basic_Emoji", ["\u{1f600}", "\u2764\ufe0f"]], ["RGI_Emoji_Flag_Sequence", ["\u{1f1e9}\u{1f1ea}"]], ["RGI_Modifier_Sequence", ["\u{1f44d}\u{1f3fd}"]], ["RGI_Emoji_ZWJ_Sequence", JOINED.slice(0, 2)], ["RGI_Emoji_Modifier_Sequence", ["\u{1f44d}\u{1f3fd}"]], ["RGI_Emoji_Tag_Sequence", JOINED.slice(-1)]];
const PROPERTIES = [["L", ["a", "ж", "\u{10400}"]], ["Lu", ["A", "Ж", "\u{10400}"]], ["Ll", ["a", "ſ", "\u{10428}"]], ["Lt", ["ǅ"]], ["N", ["1", "٣"]], ["Script=Greek", ["Σ", "ω"]], ["Script=Cyrillic", ["ж"]], ["scx=Deva", ["\u0964"]], ["Emoji", ["1", "\u{1f600}"]], ["ASCII", ["a", "K"]], ["Any", ["a", "\ud83d"]], ["White_Space", [" ", "\u3000"]], ["Uppercase", ["A", "Ⓐ"]], ["Lowercase", ["a", "ª"]], ["Changes_When_Lowercased", ["A", "\u212a"]], ["Script=Deseret", ["\u{10400}"]], ["Cs", HALVES], ["Assigned", ["a"]], ["Case_Ignorable", ["'", "\u0345"]]];
const ESCAPES = [["\\d", ["1"]], ["\\w", ["a", "_"]], ["\\s", [" ", "\u3000"]], ["\\D", ["a", "ж"]], ["\\W", ["-", "ж"]], ["\\S", ["a", "中"]]];
const SYNTAX = /[\\\][(){}/|^$*+?.-]/, DOUBLED = /[&!#%,:;<=>@`~]/;
const FLAGS = ["", "i", "i", "u", "u", "iu", "iu", "v", "v", "v", "iv", "iv", "iv", "iv"];

const swapped = (c) => { const up = c.toUpperCase(), low = c.toLowerCase(); return up !== c && [...up].length === [...c].length ? up : low; };

function made(r) {
  const flags = r.pick(FLAGS) + r.some(["d", "g", "m", "s", "y"], 0.12).join(""), sets = flags.includes("v"), points = sets || flags.includes("u");
  const seen = [];
  const say = (c) => {
    if (SYNTAX.test(c) || sets && DOUBLED.test(c)) return `\\${c}`;
    if (/\s/.test(c) || r.chance(0.15)) return points ? `\\u{${c.codePointAt(0).toString(16)}}` : `\\u${c.charCodeAt(0).toString(16).padStart(4, "0")}`;
    return c;
  };
  const single = () => { const c = r.pick(r.pick(points ? [NARROW, NARROW, WIDE, WIDE, FAR, FAR, HALVES] : [NARROW, NARROW, WIDE, HALVES])); seen.push(c); return say(c); };
  const range = () => {
    const pool = r.pick(points ? [NARROW, WIDE, FAR] : [NARROW, WIDE]), a = r.pick(pool), b = r.chance(0.5) ? r.pick(pool) : String.fromCodePoint(Math.min(a.codePointAt(0) + r.pick([1, 2, 7, 25, 300]), points ? 0x10ffff : 0xffff));
    const [low, high] = a.codePointAt(0) <= b.codePointAt(0) ? [a, b] : [b, a];
    seen.push(low, high);
    return `${say(low)}-${say(high)}`;
  };
  const escape = () => { const [name, some] = r.pick(ESCAPES); seen.push(...some); return name; };
  const property = () => { const [name, some] = r.pick(PROPERTIES); seen.push(...some); return `\\${r.chance(0.25) ? "P" : "p"}{${name}}`; };
  const quoted = () => { const some = r.list(r.pick([1, 1, 2, 3, 6, 14]), () => (r.chance(0.6) ? r.pick(WORDS) : r.pick(r.pick([NARROW, WIDE, FAR])))); seen.push(...some); return `\\q{${some.map((s) => [...s].map((c) => (SYNTAX.test(c) || DOUBLED.test(c) ? `\\${c}` : c)).join("")).join("|")}}`; };
  const strings = () => { const [name, some] = r.pick(STRINGS); seen.push(...some); return `\\p{${name}}`; };
  const many = () => r.list(r.pick([4, 9, 14]), () => { const c = r.pick(r.pick([NARROW, NARROW, WIDE])); seen.push(c); return say(c); }).join("");
  const member = (depth, texts) => r.weighted([
    [5, single], [2, range], [1.5, escape], [1, many],
    [points ? 2 : 0, property],
    [texts ? 3 : 0, quoted], [texts ? 1.5 : 0, strings],
    [sets && depth ? 1.5 : 0, () => set(depth - 1, texts)],
  ])();
  const operand = (depth, texts) => r.weighted([[3, single], [2, escape], [2, property], [texts ? 2 : 0, quoted], [texts ? 1.5 : 0, strings], [depth ? 3 : 0, () => set(depth - 1, texts)]])();
  const set = (depth, texts) => {
    const negated = r.chance(0.2), inner = texts && !negated;
    if (sets && r.chance(0.35)) return `[${negated ? "^" : ""}${r.list(r.pick([2, 2, 3]), () => operand(depth, inner)).join(r.pick(["--", "&&"]))}]`;
    return `[${negated ? "^" : ""}${r.list(r.pick([1, 2, 2, 3, 4, 6]), () => member(depth, inner)).join("")}]`;
  };
  const one = () => set(2, sets);
  const count = () => r.pick(["", "", "", "+", "+", "*", "?", "+?", "*?", "??", "{2}", "{2}", "{1,3}", "{2,}?", "{9,}"]);
  const other = () => r.pick(["", "", "\\b", "\\B", "$", "a?", ".", one, () => one() + count(), () => `(?<=${one()}${count()})`, () => `(?!${one()})`, () => `(?=${one()})`, () => `(?<!${one()})`]);
  const part = () => { const o = other(); return typeof o === "string" ? o : o(); };
  const source = r.weighted([
    [5, () => one() + count() + part()], [1, () => part() + one() + count()], [1, () => `^${one()}${count()}$`],
    [1, () => `(${one()}${count()})${r.pick(["", "+", "*", "{2}"])}${part()}`], [1, () => `(?:${one()}|${part()}${one()}${count()})${r.pick(["", "+", "{2}"])}`],
    [1, () => `(?<=${one()}${count()})${one()}`], [0.5, () => `(${one()})\\1`], [0.5, () => `(?${r.pick(["i:", "-i:", "s:"])}${one()}${count()})${part()}`],
  ])();
  const some = seen.flatMap((c) => [c, c, swapped(c)]).filter((c) => c), any = [...WORDS, ...NARROW, ...WIDE, ...FAR, ...HALVES, ...JOINED];
  const input = () => {
    const near = r.pick([0.4, 0.8, 1]), piece = () => r.pick(some.length && r.chance(near) ? some : any), body = r.list(r.pick([1, 2, 2, 3, 5, 9, 20]), piece).join("");
    return r.pick(["", "", "x", "-", "\u{1f601}", "\ud83d"]) + (r.chance(0.3) ? piece().repeat(r.pick([2, 3, 17])) : "") + body;
  };
  return { source, flags, inputs: r.list(6, input), at: r.pick([0, 0, 0, 1, 2, 3]) };
}

export const charsets = (r) => program(r.list(12, () => made(r)));
