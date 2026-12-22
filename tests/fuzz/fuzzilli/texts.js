void function () {
  "use strict";
  let seed = 0;
  const random = (n) => {
    seed = (Math.imul(seed, 1664525) + 1013904223) | 0;
    return ((seed >>> 8) % n) | 0;
  };
  const pick = (list) => list[random(list.length)];
  const attempt = (f) => {
    try {
      return f();
    } catch (error) {
      return error;
    }
  };
  const many = (n, f) => Array.from({ length: n }, f).join("");
  let letters = [];
  const alphabets = [["a", "b", "c", "-"], ["a", "b", "\n", " ", "1", "_", "B"], ["a", "\u00e9", "\u00df", "K", "s"], ["a", "\u0100", "\u0101", "b"], ["a", "\u{1f600}", "\ud83d", "\ude00", "\u017f", "\u212a"]];
  const letter = () => pick(letters);
  const literal = () => letter().replace(/[-\n]/g, (c) => (c === "\n" ? "\\n" : c));
  const escapes = ["\\d", "\\D", "\\w", "\\W", "\\s", "\\S", ".", "[^]", "\\b", "\\B", "^", "$", "\\u0101", "\\xe9", "\\p{L}", "\\P{Lu}", "\\u{1f600}", "\\p{RGI_Emoji}", "\\0"];
  const inClass = () => pick([letter, letter, () => `${pick("a0A ")}-${pick("cz9Z")}`, () => pick(["\\d", "\\w", "\\s", "\\W", "\\n", "\\-", "\\u0100-\\u0180"])])();
  const quantifier = () => pick(["*", "+", "?", "*?", "+?", "??", `{${random(4)}}`, `{${random(3)},}`, `{${random(3)},${2 + random(40)}}`, `{${random(3)},${3 + random(5)}}?`]);
  let groups = 0, loops = 0;
  const atom = (depth) => {
    const kind = random(depth > 3 ? 8 : 15);
    if (kind < 4) return literal();
    if (kind < 5) return many(1 + random(20), literal);
    if (kind < 7) return `[${random(4) ? "" : "^"}${many(random(5), inClass)}]`;
    if (kind < 8) return pick(escapes);
    if (kind < 10) return `(${++groups && ""}${alternation(depth + 1)})`;
    if (kind < 11) return `(?:${alternation(depth + 1)})`;
    if (kind < 12) return `(${pick(["?=", "?!", "?<=", "?<!"])}${alternation(depth + 1)})`;
    if (kind < 13) return `(?${pick(["i", "s", "m", "-i", "im-s"])}:${alternation(depth + 1)})`;
    if (kind < 14) return `(?<n${++groups}>${alternation(depth + 1)})`;
    return groups ? `\\${1 + random(groups)}` : literal();
  };
  const sequence = (depth) => many(1 + random(4), () => atom(depth) + (random(3) || loops++ > 3 - depth ? "" : quantifier()));
  const alternation = (depth) => many(1 + random(random(3) ? 1 : 5), (_, i) => (i ? "|" : "") + sequence(depth));
  const subject = () => {
    const unit = many(1 + random(6), letter);
    return pick([() => many(random(12), letter), () => unit.repeat(random(20)), () => letter().repeat(random(120)) + unit, () => many(random(80), letter), () => "x" + many(random(40), letter).slice(1), () => (unit + many(40, letter)).slice(random(9), random(60))])();
  };
  const patterns = () => {
    letters = pick(alphabets);
    groups = 0;
    loops = random(6) ? 0 : -40;
    const source = alternation(0);
    const re = attempt(() => new RegExp(source, pick(["", "i", "m", "s", "g", "y", "u", "v", "iu", "gi", "dg", "gu", "gsy", "giv"])));
    if (!(re instanceof RegExp)) return;
    for (let i = 0; i < 6; i++) {
      const text = subject();
      attempt(() => { re.lastIndex = random(9); re.exec(text); });
      attempt(() => { re.lastIndex = 0; return pick([() => text.replace(re, pick(["", "$1", "[$&]", "$<n1>", "$`$'", (...all) => all.length])), () => text.split(re, random(50)), () => [...text.matchAll(re)], () => text.match(re), () => text.search(re), () => re.test(text)])(); });
    }
  };
  const json = (depth) => {
    const kind = random(depth > 4 ? 6 : 10);
    const space = () => (random(8) ? "" : pick([" ", "\n\t", "    ", "\r\n                 "]));
    const quoted = () => `"${many(random(random(4) ? 8 : 60), () => (random(6) ? pick(["a", "b", "key", "\u00e9", ...(letters)]).replace(/["\\\n]/g, "") : pick(["\\n", "\\u0041", "\\u0100", "\\ud83d\\ude00", "\\\"", "\\\\", "\\/"])))}"`;
    if (kind < 2) return pick(["0", "-0", "1", "-17", "3.25", "1e3", "-2.5E-7", "123456789012", "12345678901234567890123", "0.1000000000000000055511151231257827", "1e400", "true", "false", "null"]);
    if (kind < 6) return quoted();
    const n = random(random(6) ? 5 : 40);
    if (kind < 8) return `[${space()}${many(n, (_, i) => (i ? "," + space() : "") + json(depth + 1))}${space()}]`;
    const names = Array.from({ length: n }, (_, i) => (random(3) ? `"k${i}"` : quoted()));
    const row = () => `{${space()}${names.map((name) => name + ":" + space() + json(depth + 2)).join(",")}${space()}}`;
    return random(3) ? row() : `[${many(1 + random(6), (_, i) => (i ? "," : "") + row())}]`;
  };
  const documents = () => {
    letters = pick(alphabets);
    let text = json(0);
    const value = attempt(() => JSON.parse(text));
    attempt(() => JSON.parse(text, (key, x) => (random(9) ? x : undefined)));
    const printed = attempt(() => JSON.stringify(value, random(3) ? null : ["k0", "k1", 1], pick([0, 0, 2, "\u0100"])));
    attempt(() => JSON.parse(printed));
    for (let i = 0; i < 4; i++) {
      const at = random(text.length + 1);
      attempt(() => JSON.parse(text.slice(0, at) + pick(["", "\"", "\\", "}", "]", ",", "\u0100", "\u0000", "1"]) + text.slice(at + random(3))));
    }
  };
  const big = () => {
    const n = random(random(5) ? 90 : 2500);
    const digits = many(Math.ceil(n / 8) + 1, () => (random(5) ? (seed >>> 0).toString(16).padStart(8, "0") : pick(["00000000", "ffffffff"])));
    return BigInt("0x" + digits) * (random(2) ? 1n : -1n);
  };
  const integers = () => {
    const a = big(), b = big(), shift = BigInt(random(700));
    for (const f of [() => a / b, () => a % b, () => (a * b) / b, () => (a * b + a) % b, () => a - b, () => a & b, () => a | b, () => a ^ b, () => a << shift, () => a >> shift, () => ~a, () => BigInt.asIntN(random(200), a), () => BigInt.asUintN(random(200), a), () => BigInt(a.toString(2 + random(35)).length), () => BigInt(a.toString()), () => Number(a), () => a == Number(b), () => a < 1.5, () => (a % 1000n) ** BigInt(random(60))]) if (random(2)) attempt(f);
  };
  const strings = () => {
    letters = pick(alphabets);
    let text = subject() + (random(4) ? "" : subject().repeat(random(60)));
    const part = pick([letter(), text.slice(random(20), random(40)), many(2 + random(20), letter), ""]);
    if (random(3) === 0) text = text + part;
    if (random(3) === 0) text = text.slice(1 + random(5));
    for (const f of [() => text.indexOf(part, random(9)), () => text.lastIndexOf(part, random(99)), () => text.includes(part), () => text.split(part), () => text.split(""), () => text.replaceAll(part, "$&-\u0100"), () => text.replace(part, () => letter()), () => text.toUpperCase(), () => text.toLowerCase(), () => text.normalize(pick(["NFC", "NFD", "NFKC", "NFKD"])), () => text.trim(), () => text.padStart(random(300), part), () => text.at(-random(9)), () => [...text].reverse().join(part), () => escape(text), () => unescape(escape(text) + "%u01"), () => encodeURIComponent(text), () => decodeURIComponent(encodeURIComponent(text.toWellFormed()) + pick(["", "%", "%f0%9f"])), () => text.localeCompare(part), () => Object.keys({ [text]: 1, [part]: 2 }), () => [text, part, letter(), ...text].sort(), () => Number(text), () => parseFloat("1" + "0".repeat(random(400)) + "." + many(random(30), () => random(10)) + "e" + (random(700) - 350)), () => BigInt("9".repeat(random(400))), () => Date.parse(pick(["2020-01-0", "2020-01-01T10:", "Jan 5 20", "+01000", "12/12/20 "]) + many(random(4), () => pick(["1", "2", ":", "Z", " ", "+", "GMT", "pm", "\u0100"]))), () => (random(1e6) * 1.37 ** random(900)).toFixed(random(101)), () => (1.1 ** (random(4000) - 2000)).toPrecision(1 + random(100)), () => (random(1e6) / 7).toString(2 + random(35)), () => new Uint8Array(random(80)).toBase64(), () => Uint8Array.fromBase64(btoaLike(random(60))), () => Uint8Array.fromHex("0a".repeat(random(50)) + pick(["", "g", "0"]))]) if (random(3) === 0) attempt(f);
  };
  const btoaLike = (n) => many(n, () => pick("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/ =\n"));
  globalThis.texts = (start) => {
    seed = start;
    for (let i = 0; i < 30; i++) pick([patterns, patterns, patterns, documents, integers, strings, strings])();
    if (random(4) === 0) gc();
  };
}();
