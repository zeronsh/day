const f = require("date-fns");

module.exports = function () {
  const base = new Date(2024, 0, 31, 13, 45, 6, 789);
  let acc = 0;
  for (let i = 0; i < 4000; i++) {
    const d = f.addMinutes(f.addDays(base, i), i * 7);
    const s = f.format(d, "yyyy-MM-dd'T'HH:mm:ss.SSS EEEE do MMMM QQQ I/R w h:mm a");
    for (let k = 0; k < s.length; k++) acc = (acc * 31 + s.charCodeAt(k)) | 0;
    if (i % 800 === 0) show("format", s);
  }
  show("acc", acc);
  show("add", [f.addMonths(base, 1), f.subYears(base, 4), f.add(base, { months: 1, days: 2, hours: 3 }), f.startOfWeek(base), f.endOfQuarter(base), f.lastDayOfMonth(base)].map((d) => d.toISOString()));
  show("diff", [f.differenceInMonths(new Date(2024, 5, 1), base), f.differenceInBusinessDays(new Date(2024, 5, 1), base), f.formatDistance(base, new Date(2024, 5, 1)), f.formatDistanceStrict(base, new Date(2023, 5, 1), { addSuffix: true }), f.intervalToDuration({ start: base, end: new Date(2025, 3, 2) })]);
  show("parse", ["2024-02-29", "29/02/2024", "Feb 29, 2024", "bad"].map((s, i) => { const d = f.parse(s, ["yyyy-MM-dd", "dd/MM/yyyy", "MMM d, yyyy", "yyyy"][i], base); return f.isValid(d) ? f.formatISO(d) : String(d); }));
  show("iso", ["2024-W05-3", "2024-061", "2024-01-31T10:00:00+05:30", "x"].map((s) => String(f.parseISO(s).getTime())));
  show("range", f.eachWeekOfInterval({ start: base, end: f.addMonths(base, 2) }).map((d) => f.format(d, "P")));
  try { f.format(new Date(NaN), "P"); } catch (e) { show("error", [e.name, e.message]); }
};
