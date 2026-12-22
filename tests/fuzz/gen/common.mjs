export const PRELUDE = `const BUILTIN = new Set([Object, Function, Array, Number, String, Boolean, Symbol, BigInt, Promise, Map, Set, WeakMap, WeakSet, RegExp, Date, Error, Iterator].map((f) => f.prototype));
function E(e) { return e instanceof Error ? e.name : "thrown " + S(e, 1); }
function K(k) { return typeof k === "symbol" ? k.toString() : k; }
function S(v, d) {
  d = d | 0;
  if (typeof v === "string") return "'" + v + "'";
  if (typeof v === "number") return v === 0 && 1 / v < 0 ? "-0" : "" + v;
  if (typeof v === "bigint") return v + "n";
  if (typeof v === "symbol") return v.toString();
  if (typeof v === "function") return "fn";
  if (v === null || typeof v !== "object") return "" + v;
  if (d > 2) return "..";
  if (v === globalThis) return "global";
  if (BUILTIN.has(v)) return "builtin";
  try {
    if (v instanceof Error) return v.name;
    var s = "", i, k, a = Array.isArray(v), n = a ? v.length : 0, keys = Reflect.ownKeys(v), c = 0;
    if (a) for (i = 0; i < n && i < 40; i++) s += (i ? "," : "") + (Object.hasOwn(v, i) ? S(v[i], d + 1) : "hole");
    if (a && n > 40) s += ",#" + n;
    for (i = 0; i < keys.length; i++) {
      k = keys[i];
      if (a && (k === "length" || (typeof k === "string" && +k < 40))) continue;
      if (c++ > 30) { s += ",+" + keys.length; break; }
      var p = Reflect.getOwnPropertyDescriptor(v, k);
      if (!p) continue;
      s += (s ? "," : "") + K(k) + (p.enumerable ? "" : "~") + (p.configurable ? "" : "!");
      s += "value" in p ? (p.writable ? ":" : "=") + S(p.value, d + 1) : (p.get ? "<" : "") + (p.set ? ">" : "");
    }
    return (a ? "[" : "{") + s + (a ? "]" : "}");
  } catch (e) { return "S!" + E(e); }
}
function P() { for (var s = "", i = 0; i < arguments.length; i++) s += (i ? " " : "") + S(arguments[i]); print(s.isWellFormed() ? s : escape(s)); }
function T(f) { try { return f(); } catch (e) { return E(e); } }
`;

export const NUMS = ["0", "-0", "1", "-1", "2", "3", "7", "31", "32", "33", "0.5", "-0.5", "1.5", "NaN", "Infinity", "-Infinity",
  "2147483647", "2147483648", "-2147483648", "-2147483649", "4294967295", "4294967296", "1073741824", "-1073741824", "65535", "65536",
  "32767", "32768", "-32768", "-32769", "46341", "9007199254740991", "9007199254740992", "-9007199254740991", "1e21", "1e300", "5e-324", "1e-7", "0.1", "255", "256"];
export const PRIMS = [...NUMS, "''", "'0'", "'5'", "' 12 '", "'-0'", "'abc'", "'0x1f'", "'1e3'", "'Infinity'", "true", "false", "null", "undefined", "10n", "-3n", "0n", "2147483648n"];
export const VALUES = [...PRIMS, "[]", "[7]", "[1,2]", "({})", "({ valueOf() { return 42; } })", "({ toString() { return '9'; } })", "({ valueOf() { return {}; }, toString() { return 'ts'; } })",
  "({ valueOf() { throw new RangeError('v'); } })", "({ [Symbol.toPrimitive](h) { return h === 'number' ? 3 : h; } })", "Symbol.iterator", "({ valueOf() { return -0; } })", "({ valueOf() { return 5n; } })"];

export const small = (r) => (r.chance(0.75) ? String(r.range(-3, 12)) : r.pick(NUMS));
export const indent = (s) => s.replace(/^(?=.)/gm, "  ");
export const block = (lines) => "{\n" + indent(lines.join("\n")) + "\n}";
