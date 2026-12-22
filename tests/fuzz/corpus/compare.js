const V = [0, -0, 1, -1, 1.5, NaN, Infinity, 2147483648, "1", "", "a", "b", null, undefined, true, false, 1n, [1], {}];
const T1 = { lt: (a, b) => { if (a < b) return 1; return 0; }, le: (a, b) => { if (a <= b) return 1; return 0; }, gt: (a, b) => { if (a > b) return 1; return 0; }, ge: (a, b) => { if (a >= b) return 1; return 0; },
  nlt: (a, b) => { if (!(a < b)) return 1; return 0; }, nle: (a, b) => { if (!(a <= b)) return 1; return 0; }, ngt: (a, b) => { if (!(a > b)) return 1; return 0; }, nge: (a, b) => { if (!(a >= b)) return 1; return 0; },
  eq: (a, b) => { if (a == b) return 1; return 0; }, ne: (a, b) => { if (a != b) return 1; return 0; }, seq: (a, b) => { if (a === b) return 1; return 0; }, sne: (a, b) => { if (a !== b) return 1; return 0; },
  vlt: (a, b) => +(a < b), vle: (a, b) => +(a <= b), vgt: (a, b) => +(a > b), vge: (a, b) => +(a >= b), veq: (a, b) => +(a == b), vsq: (a, b) => +(a === b),
  and: (a, b) => (a < b && b < a ? 1 : 0), or: (a, b) => (a < b || a >= b ? 1 : 0), while: (a, b) => { let n = 0; while (a < b && n < 2) n++; return n; }, for_: (a, b) => { let n = 0; for (; !(a >= b); ) if (++n > 2) break; return n; } };
for (const k in T1) P(k, V.map((a) => V.map((b) => T1[k](a, b)).join("")).join(" "));
const I = { lt: (a) => a < 1, le: (a) => a <= 1, gt: (a) => a > -1, ge: (a) => a >= -1, seq: (a) => a === 1, eq: (a) => a == 1, big: (a) => a < 40000, neg: (a) => a > -40000, k: (a) => a === 1.5, s: (a) => a === "a", n: (a) => a == null, u: (a) => a === undefined, t: (a) => !!a, c: (a) => (a ? "T" : "F") };
for (const k in I) P(k, V.map((a) => (I[k](a) === true ? 1 : I[k](a) === false ? 0 : I[k](a))).join(""));
const sw = (x) => { switch (x) { case 0: return "0"; case 1: return "1"; case 2: return "2"; case 3: return "3"; case 5: return "5"; case "1": return "s1"; case NaN: return "nan"; default: return "d"; } };
P([0, -0, 1, 1.0, 2, 3, 4, 5, 6, -1, "1", NaN, 1.5, null, 4294967296, 1n].map(sw));
const dense = (x) => { let r = ""; switch (x) { case 10: r += "a"; case 11: r += "b"; break; case 12: r += "c"; default: r += "d"; case 13: r += "e"; case 14: r += "f"; } return r; };
P([9, 10, 11, 12, 13, 14, 15, 10.5, "10", 2147483647, -2147483648, 4294967306].map(dense));
const ev = []; const sideCase = (x) => { switch (x) { case (ev.push(1), 1): return "a"; case (ev.push(2), 2): return "b"; default: return "z"; case (ev.push(3), 3): return "c"; } }; P(sideCase(3), sideCase(9), sideCase(1), ev);
const lexsw = (x) => { switch (x) { case 0: let y = 1; case 1: y = 2; return y; } }; P(lexsw(0), T(() => lexsw(1)));
const zs = (x) => { switch (x) { case 1: return 1; case -0: return "zero"; case 2: return 2; case 3: return 3; case 4: return 4; case 0: return "late"; } }; P([0, -0, 1, "0", 4].map(zs));
