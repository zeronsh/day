const { h, Fragment, createContext, Component } = require("preact"), hooks = require("preact/hooks"), { renderToString } = require("preact-render-to-string");
const { signal, computed, effect, batch, untracked } = require("@preact/signals-core");

const Theme = createContext("t0");
const Cell = ({ v }) => h("td", { class: hooks.useContext(Theme), "data-v": v }, v % 5 ? v : h("em", null, "<", v, ">"));
class Table extends Component { constructor() { super(); this.state = { n: 0 }; } render({ rows }, { n }) { return h("table", null, rows.map((r) => h("tr", { key: r[0], style: { color: "red", top: n } }, r.map((v) => h(Cell, { v }))))); } }

module.exports = function () {
  const rows = Array.from({ length: 200 }, (_, y) => Array.from({ length: 10 }, (_, x) => x * y));
  for (let i = 0; i < 15; i++) show("html", renderToString(h(Theme.Provider, { value: "t" + i }, h(Table, { rows }), h(Fragment, null, "a & b", null, false, 0))));
  const cells = Array.from({ length: 300 }, (_, i) => signal(i));
  const sums = Array.from({ length: 30 }, (_, k) => computed(() => { let s = 0; for (let i = 0; i < 10; i++) s += cells[k * 10 + i].value; return s; }));
  const total = computed(() => sums.reduce((s, c) => s + c.value, 0)), even = computed(() => total.value % 2 === 0), log = [];
  let runs = 0;
  const stop = effect(() => { runs++; log.push(even.value ? total.value : -1); return () => { runs += 0.5; }; });
  for (let i = 0; i < 3000; i++) batch(() => { cells[i % 300].value += 2; cells[(i * 7) % 300].value += i % 3; });
  stop();
  cells[0].value = -1000;
  show("signals", [runs, log.length, log.slice(-5), total.value, untracked(() => total.peek())]);
  const a = signal(1), b = computed(() => { if (a.value > 2) throw new Error("big"); return a.value; });
  a.value = 3;
  try { b.value; } catch (e) { show("error", e.message); }
  const loop = signal(0);
  try { effect(() => { loop.value = loop.value + 1; }); } catch (e) { show("cycle", e.message); }
};
