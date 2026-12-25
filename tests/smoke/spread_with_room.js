const p = typeof print === "function" ? print : console.log;
const make = [(a, x) => [...a, x], (a, x) => [...a, x, x], (a, x) => [...a, x, x, x], (a, x) => [x, ...a, , ,], (a, x) => [...a, ...a, x, , x], (a, x) => [x, x, ...a, x, x, x, x, x, x, x, x, x, x], (a, x) => [...a, , ...a, ,]];
const text = (a) => a.length + ":" + Array.from({ length: a.length }, (_, i) => i in a ? String(a[i]?.v ?? a[i]) : "-").join();
for (const f of make) { const out = []; for (let n = 0; n < 16; n++) { const a = Array.from({ length: n }, (_, i) => ({ v: i })); if (n > 2) delete a[1]; const r = f(a, { v: "x" }); r.push(1); r.unshift(0); r.length += 2; out.push(text(r)); } p(out.join(" ")); }
