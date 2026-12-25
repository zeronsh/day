function rows(n) { const a = []; for (let i = 0; i < n; i++) a.push({ i, s: (i * 7919) % 101 }); return a }
function where(e) { return e.stack.split("\n").filter((l) => l.includes("sort_calls_return.js") && l.includes("(") && !l.includes("<anonymous>")).map((l) => l.trim().split(" ")[1].replace("Object.", "")).join(" ") }
const told = []
function byObject(l, r) { return { valueOf() { if (told.length < 2) told.push(where(new Error("in"))); return l.s - r.s || l.i - r.i } } }
function sortedByObjects() { return rows(200).sort(byObject) }
const byInts = rows(200).sort((l, r) => l.s - r.s || l.i - r.i)
console.log(sortedByObjects().every((r, i) => r.i === byInts[i].i), told.join(" | "))
function byHalves(l, r) { return (l.s - r.s) / 2 || (l.i - r.i) / 4 }
console.log(rows(200).sort(byHalves).every((r, i) => r.i === byInts[i].i))
function thrower(at) { let n = 0; return function late(l, r) { if (++n === at) throw new Error("at " + at); return l.s - r.s } }
function attempt(at) { try { rows(100).sort(thrower(at)); return "none" } catch (e) { return e.message + " " + where(e) } }
for (const at of [1, 2, 77, 300, 5000]) console.log(attempt(at))
function after() { rows(50).sort((l, r) => r.s - l.s); return where(new Error("after")) }
console.log(after())
function nested(l, r) { const inner = rows(40).sort((a, b) => b.s - a.s || a.i - b.i); return l.s - r.s || (inner[0].s - 100) || l.i - r.i }
console.log(rows(60).sort(nested).map((r) => r.i).join())
console.log(rows(60).sort(function (l, r, more) { return more === undefined && arguments.length === 2 ? l.s - r.s || l.i - r.i : 0 }).map((r) => r.i).join())
console.log(rows(60).sort(function () { return arguments[0].s - arguments[1].s || arguments[0].i - arguments[1].i }).map((r) => r.i).join())
function* taking() { const x = rows(80).sort((l, r) => l.s - r.s || l.i - r.i); yield x[0].i; yield x[79].i + where(new Error("g")).split(" ")[0] }
console.log([...taking()].join())
console.log(rows(80).sort(({ s, i }, { s: t, i: j }) => (s < t ? -1 : s > t ? 1 : i - j)).slice(0, 9).map((r) => r.i).join())
console.log(rows(90).sort((l, r) => String(l.s - r.s || l.i - r.i)).slice(0, 9).map((r) => r.i).join())
