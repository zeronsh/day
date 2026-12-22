const moment = require("moment");

module.exports = function () {
  const base = moment.utc("2024-01-31T13:45:06.789Z");
  let acc = 0;
  for (let i = 0; i < 6000; i++) {
    const s = base.clone().add(i, "days").subtract(i * 3, "minutes").format("dddd, MMMM Do YYYY, h:mm:ss a [w]WW GGGG DDDo Q X");
    for (let k = 0; k < s.length; k++) acc = (acc * 31 + s.charCodeAt(k)) | 0;
    if (i % 1500 === 0) show("format", s);
  }
  show("acc", acc);
  show("parse", ["2024-02-29", "20130208T080910", "2013-W06-5", "Mon, 06 Mar 2017 21:22:23 z"].map((s) => moment.utc(s, moment.ISO_8601).isValid() + " " + moment.utc(s, [moment.ISO_8601, moment.RFC_2822]).valueOf()));
  show("custom", [["12-25-1995", "MM-DD-YYYY"], ["5th of May 2020 3 PM", "Do [of] MMMM YYYY h A"], ["99/1", "YY/M"], ["31 Feb 2020", "D MMM YYYY"]].map(([s, p]) => { const m = moment.utc(s, p, true); return [m.isValid(), m.toISOString()]; }));
  show("relative", [[-5, "s"], [-50, "minutes"], [3, "days"], [-14, "months"], [30, "years"]].map(([n, u]) => moment.duration(n, u).humanize(true)));
  show("math", [base.clone().endOf("month").toISOString(), base.clone().startOf("isoWeek").format(), base.diff("2020-02-29", "months", true).toFixed(6), base.isBetween("2024-01-01", "2024-12-31"), base.clone().add(1, "month").format("L LT"), moment.duration("P1Y2M10DT2H30M").toISOString(), moment.duration(123456789).asHours().toFixed(4)]);
  show("calendar", base.clone().add(1, "day").calendar(base));
  moment.defineLocale("xx", { parentLocale: "en", months: "a_b_c_d_e_f_g_h_i_j_k_l".split("_"), relativeTime: { future: "in %s!", s: "now" } });
  show("locale", [moment.utc(0).locale("xx").format("MMMM"), moment.duration(5, "s").locale("xx").humanize(true)]);
};
