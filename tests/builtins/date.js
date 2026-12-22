const iso = d => isNaN(d) ? "NaN" : new Date(d).toISOString();
const local = d => [d.getFullYear(), d.getMonth(), d.getDate(), d.getDay(), d.getHours(), d.getMinutes(), d.getSeconds(), d.getMilliseconds()].join(" ");
const utc = d => [d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate(), d.getUTCDay(), d.getUTCHours(), d.getUTCMinutes(), d.getUTCSeconds(), d.getUTCMilliseconds()].join(" ");
for (const t of [0, -1, 1, 951782399999, 951782400000, -62198755200000, 253402300800000, 8.64e15, -8.64e15, 1e12, -5e11]) {
  const d = new Date(t);
  console.log(t, d.toISOString(), "|", d.toUTCString(), "|", utc(d), "|", JSON.stringify(d));
  const back = new Date(d.getFullYear(), d.getMonth(), d.getDate(), d.getHours(), d.getMinutes(), d.getSeconds(), d.getMilliseconds());
  if (d.getFullYear() > 99) console.log(+back === t, Date.parse(d.toString()) === Math.floor(t / 1000) * 1000, local(back) === local(d));
}
for (const t of [8.64e15 + 1, -8.64e15 - 1, NaN, Infinity, 1.9, -1.9, -0.5, "2012-01-01", null, undefined, true, "", {}, [], [2020]]) console.log(typeof t, iso(new Date(t)));
console.log(Object.is(new Date(-0).getTime(), 0), Object.is(Date.UTC(1970, 0, 1, 0, 0, 0, -0), 0));
for (const s of ["2000", "2000-01", "2000-01-02", "2000-01-02T03:04Z", "2000-01-02T03:04:05Z", "2000-01-02T03:04:05.6Z", "2000-01-02T03:04:05.6789Z", "2000-01-02T03:04:05+01:30",
  "2000-01-02T24:00:00Z", "2000-01-02T24:00:01Z", "2000-01-02T25:00Z", "2000-13-01", "2000-00-01", "2000-01-32", "2000-01-02T3:04Z", "+002000-01-01T00:00:00Z", "-000001-01-01T00:00:00Z",
  "-000000-01-01T00:00:00Z", "+275760-09-13T00:00:00.000Z", "+275760-09-13T00:00:00.001Z", "2000-01-02T03:04:05-00:00", "2000-01-02T03:04:05-24:00", "2000-01-02T",
  "Sat, 01 Jan 2000 08:00:00 GMT", "Sat, 01-Jan-2000 08:00:00 UT", "Tue Mar 01 2000 10:11:12 GMT+0100 (CET)", "January 1, 2000 10:00 PM GMT", "1 Jan 2000 12:00 am Z", "1/2/2000 3:04 UTC",
  "2000/1/2 UTC", "Jan 1 2000 10:00 -5", "Jan 1 2000 10:00 +02:30", "Jan 1 2000 1:00 PST", "Jan 1 2000 1:00 EDT", "(note) Jan 1 2000 GMT", "Jan 1 2000 13:00 pm", "foo", "", "Jan 32 2000", "Jan 1 2000 foo"])
  console.log(JSON.stringify(s), iso(Date.parse(s)));
for (const [a, b] of [["1/2/2000", [2000, 0, 2]], ["1/2/99", [1999, 0, 2]], ["1/2/49", [2049, 0, 2]], ["2000-1-2", [2000, 0, 2]], ["2000-01-02 03:04:05", [2000, 0, 2, 3, 4, 5]],
  ["Jan 1 2000 1:02:03.456", [2000, 0, 1, 1, 2, 3, 456]], ["2000-01-02T03:04", [2000, 0, 2, 3, 4]], ["1/2/2000, 10:00:00\u202fPM", [2000, 0, 2, 22]], ["Jan 1", [2001, 0, 1]]])
  console.log(a, +new Date(a) === +new Date(...b));
console.log(Date.UTC(2000), Date.UTC(), Date.UTC(99, 0), Date.UTC(100, 0), Date.UTC(2000, 14, -3, 100, 100, 100, 5000), Date.UTC(275760, 8, 13, 0, 0, 0, 1), Date.UTC(1970, 0, 213503982336, 0, 0, 0, -18446744073709552000), Date.UTC(-271821, 3, 20), Date.UTC(1e9, -12e9));
const setters = { setUTCFullYear: [[2020], [2020, 1, 30], [0, 0, 1], [NaN]], setUTCMonth: [[12], [-1, 0], [1.9]], setUTCDate: [[0], [400], [-400]], setUTCHours: [[25, 61, 61, 1001], [-1]], setUTCMinutes: [[90, 90, 9000], []],
  setUTCSeconds: [[-1, -1]], setUTCMilliseconds: [[1e12], [-1]], setTime: [[5.5], [NaN], [1e30]] };
for (const k in setters) for (const a of setters[k]) { const d = new Date(1582979696123), r = d[k](...a); console.log(k, JSON.stringify(a), r, r === d.getTime() || isNaN(d), iso(d)); }
for (const k of ["FullYear", "Month", "Date", "Hours", "Minutes", "Seconds", "Milliseconds"]) { const d = new Date(2024, 1, 29, 13, 14, 15, 16); d["set" + k](7); console.log(k, local(d)); }
const bad = new Date(NaN);
console.log(String(bad), bad.toUTCString(), bad.toDateString(), bad.toTimeString(), bad.toLocaleString(), bad.toJSON(), bad.getDay(), bad.setMonth(3), bad.setHours(1), bad.getTimezoneOffset(), bad.getYear());
bad.setFullYear(2001); console.log(local(bad));
try { new Date(NaN).toISOString(); } catch (e) { console.log(e.constructor.name); }
const y = new Date(2000, 5, 6, 7); console.log(y.getYear(), y.setYear(95) === +y, local(y).slice(0, 8), Date.prototype.toGMTString === Date.prototype.toUTCString);
const log = [];
const n = (k, v) => ({ valueOf() { log.push(k); return v; } });
new Date(n("y", NaN), n("m", 0), n("d", 1), n("h", 0)); new Date(NaN).setHours(n("H", 1), n("M", 1), n("S", 1), n("s", 1), n("no", 1)); console.log(log.join());
const p = Date.prototype[Symbol.toPrimitive];
const o = { toString() { return "str"; }, valueOf() { return 7; } };
console.log(p.call(o, "string"), p.call(o, "default"), p.call(o, "number"), p.name, p.length, typeof (new Date(5) + 1), new Date(5) - 1, `${new Date(NaN)}`);
for (const f of [() => p.call(o, "x"), () => p.call(1, "number"), () => Date.prototype.getTime.call({}), () => new Date(Symbol()), () => new Date(1n), () => Date.prototype.toJSON.call({ toISOString: 1 })]) try { console.log(f()); } catch (e) { console.log(e.constructor.name); }
console.log(Date.prototype.toJSON.call({ toISOString() { return "mine"; } }), new Date(new Date(77)).getTime(), typeof Date(), Date.length, Date.name, Date.UTC.length, Object.prototype.toString.call(new Date(0)));
class Sub extends Date { extra() { return this.getUTCFullYear(); } }
const s = new Sub(0); console.log(s.extra(), s instanceof Sub, s instanceof Date, Date.now() - new Date().getTime() <= 0, Date.now() > 1.7e12, Number.isInteger(Date.now()));
console.log(new Date(2024, 0, 5, 0, 7, 9).toLocaleString(), "|", new Date(2024, 11, 25, 12).toLocaleDateString(), "|", new Date(2024, 11, 25, 23, 59, 59).toLocaleTimeString());
console.log([1234567.8915, -0, 0, NaN, -Infinity, 1e21, 1e25, 0.0005, 0.0015, 0.00049, 1.0005, 999.9996, 999999.9996, 123, 1234, 2.5e-7, 123456789012345680000, -0.0001, 0.5, 100, 1e6].map(x => x.toLocaleString()).join(" "));
console.log((1234.5).toLocaleString(undefined, { minimumFractionDigits: 2 }), (1234.5678).toLocaleString("en-US", { maximumFractionDigits: 1 }), (0.6).toLocaleString("en-US", { maximumFractionDigits: 0 }), (5).toLocaleString("en-US", { minimumFractionDigits: 5 }), (1.23456789).toLocaleString("en-US", { maximumFractionDigits: 6 }));
console.log(12345678901234567890n.toLocaleString(), (-1234n).toLocaleString(), (-123n).toLocaleString(), 0n.toLocaleString());
