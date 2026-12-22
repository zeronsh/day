const peggy = require("peggy/browser/peggy.min.js");

module.exports = function () {
  const calc = `
    { const ops = { "+": (a, b) => a + b, "-": (a, b) => a - b, "*": (a, b) => a * b, "/": (a, b) => a / b }; }
    start = _ @sum _
    sum = head:product tail:(_ @[+-] _ @product)* { return tail.reduce((l, [o, r]) => ops[o](l, r), head); }
    product = head:power tail:(_ @[*/] _ @power)* { return tail.reduce((l, [o, r]) => ops[o](l, r), head); }
    power = b:unary _ "^" _ e:power { return b ** e; } / unary
    unary = "-" u:unary { return -u; } / "(" _ @sum _ ")" / number
    number "number" = $([0-9]+ ("." [0-9]+)?) { return parseFloat(text()); }
    _ "space" = [ \\t\\n]*`;
  const parser = peggy.generate(calc);
  const long = Array.from({ length: 1500 }, (_, i) => `(${i} + ${i % 7}.5) * -2 ^ 2 / 3`).join(" - ");
  show("calc", [parser.parse("1 + 2 * (3 - 4) ^ 2 ^ 1 / 5"), parser.parse(long)]);
  for (const bad of ["1 +", "(2", "a", "1 ** 2", ""]) try { parser.parse(bad); } catch (e) { show("error", [e.name, e.message, e.location, e.expected.length]); show("format", e.format([{ source: undefined, text: bad }])); }
  const json = `
    value = _ @(object / array / string / number / "true" { return true; } / "false" { return false; } / "null" { return null; }) _
    object = "{" _ m:member|.., ","| _ "}" { return Object.fromEntries(m); }
    member = _ k:string _ ":" v:value { return [k, v]; }
    array = "[" @value|.., ","| "]" / "[" _ "]" { return []; }
    string = "\\"" c:char* "\\"" { return c.join(""); }
    char = [^"\\\\] / "\\\\" @("n" { return "\\n"; } / "u" h:$[0-9a-f]i|4| { return String.fromCharCode(parseInt(h, 16)); } / .)
    number = $("-"? [0-9]+ ("." [0-9]+)? ([eE] [+-]? [0-9]+)?) { return Number(text()); }
    _ = [ \\n\\t\\r]*`;
  const data = Array.from({ length: 400 }, (_, i) => ({ id: i, name: "n\"\u00e9\n" + i, list: [1.5, -2e3, null, true, []], o: { p: {} } }));
  const reader = peggy.generate(json, { cache: false }), memo = peggy.generate(json, { cache: true });
  show("json", [JSON.stringify(reader.parse(JSON.stringify(data, null, 1))) === JSON.stringify(data), JSON.stringify(memo.parse(JSON.stringify(data.slice(0, 80)))) === JSON.stringify(data.slice(0, 80))]);
  const source = peggy.generate(calc, { output: "source", format: "commonjs" });
  show("source", source.replace(/^\/\/.*$/gm, ""));
  for (const bad of ["a = b", "a = a", "a = ''*", "a = [z-a]", "a = 'x'\na = 'y'"]) try { peggy.generate(bad); show("bad", "accepted"); } catch (e) { show("bad", e.message); }
};
