const values = [undefined, null, true, false, 0, -0, 1, 2, NaN, "", "null", "true", {}, Symbol.iterator, 0n, 1n, 2.5];
function branches(x) {
  let out = "";
  if (x === null) out += "n"; if (null === x) out += "N"; if (x !== null) out += "-n";
  if (x === undefined) out += "u"; if (void 0 !== x) out += "-u";
  if (x === true) out += "t"; if (true !== x) out += "-t";
  if (!(x === false)) out += "-f"; if (false === x) out += "f";
  if (x == null) out += "l"; if (x == true) out += "1"; if (x != false) out += "-0";
  out += x === null || x === true ? "a" : x !== false && x !== undefined ? "b" : "c";
  return out;
}
function cases(x) {
  switch (x) {
    case null: return "null";
    case true: return "true";
    case undefined: return "undefined";
    case false: return "false";
    case NaN: return "never";
    case 0: return "zero";
    case "": return "empty";
    default: return "other";
  }
}
for (const x of values) console.log(String(x), branches(x), cases(x));
console.log(/a/.exec("a") === true, /a/.exec("b") === false, /a/.exec("b") === null, /a/.exec("a") !== null);
if (/a/.exec("a") === true) console.log("wrong");
if (/a/.exec("b") === false) console.log("wrong");
if (/a/.exec("b") === undefined) console.log("wrong");
if (/a/.exec("b") !== null) console.log("wrong");
if (/a/.exec("a") === null) console.log("wrong");
let list = null;
for (let i = 0; i < 5; i++) list = { i, next: list };
let n = 0;
while (list !== null) { n += list.i; list = list.next; }
let more = true, turns = 0;
do { turns++; more = turns < 4; } while (more === true);
console.log(n, turns);
