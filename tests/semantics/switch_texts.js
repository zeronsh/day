const log = [];
function pick(x) {
  switch (x) {
    case "alpha": return 1;
    case "beta": case "gamma": return 2;
    case "10": return 3;
    case "": return 4;
    case "\u00e9t\u00e9": return 5;
    case "\u4f60\u597d": return 6;
    case "alpha": return 7;
    case 10: return 8;
    case null: return 9;
    case undefined: return 10;
    case 1.5: return 11;
    case true: return 12;
    case "constructor": return 13;
    case "a much longer label that nobody interns by accident, or do they": return 14;
    case NaN: return 15;
    default: return 0;
  }
}
const parts = ["al", "pha", "be", "ta", "gam", "ma", "1", "0", "\u00e9", "t\u00e9", "\u4f60", "\u597d"];
const subjects = ["alpha", "beta", "gamma", "10", "", "\u00e9t\u00e9", "\u4f60\u597d", "constructor", "Alpha", "alph", "1.5", "null", "a much longer label that nobody interns by accident, or do they",
  10, 10.0, 1.5, 0, -1, 7, NaN, null, undefined, true, false, 10n, {}, [], ["alpha"], new String("alpha"), Symbol("alpha"), () => 1];
for (let i = 0; i < parts.length; i += 2) subjects.push(parts[i] + parts[i + 1], `${parts[i]}${parts[i + 1]}`, ("x" + parts[i] + parts[i + 1]).slice(1), (parts[i] + parts[i + 1] + "\u4f60").slice(0, -1));
const long = "a much longer label that nobody interns by accident, or do they";
subjects.push(("\u4f60" + long).slice(1), (long + long).slice(long.length), long.split("").join(""), String.fromCharCode(...[..."alpha"].map((c) => c.charCodeAt(0))));
for (let round = 0; round < 2; round++) log.push(subjects.map(pick).join());
function through(x) {
  let s = "";
  switch (x) {
    default: s += "d";
    case "a": s += "a";
    case "b": s += "b"; break;
    case "c": { let y = x + "!"; s += y; }
    case "d": s += "d";
    case "e": case "f": s += "f"; if (x === "e") break;
    case "g": s += "g";
  }
  return s;
}
log.push([..."abcdefgh", 1, undefined].map(through).join());
function later(x, f) { switch (x) { case "a": return 1; case "b": return 2; case "c": return 3; case "d": return 4; case "e": return 5; case f(): return 6; case "g": return 7; case "h": return 8; } return 9; }
log.push(["a", "e", "f", "g", "z"].map((x) => later(x, () => (log.push("asked " + x), "f"))).join());
function* resumed(x) { switch (x) { case "a": case "b": case "c": yield "abc"; case "d": case "e": yield "de"; break; case "f": yield "f"; case "g": yield "g"; } }
log.push([..."abcdefgh"].map((x) => [...resumed(x)].join("-")).join());
const names = Array.from({ length: 300 }, (_, i) => "name_" + i * 7);
const big = Function("x", "switch (x) {" + names.map((n, i) => `case "${n}": return ${i};`).join("") + "} return -1;");
let sum = 0;
for (const n of names) sum += big(n) * 3 + big(n + "x");
log.push(sum, big("name_2093"), big("name_0"), big(0));
function nested(x, y) { outer: switch (x) { case "a": case "b": case "c": case "d": case "e": case "f": switch (y) { case "1": break outer; case "2": case "3": case "4": case "5": case "6": return x + y; } return "in"; } return "out"; }
log.push(["1", "2", "6", 2].map((y) => nested("c", y)).join(), nested("z", "1"));
console.log(log.join("\n"));
