const React = require("react"), { renderToString } = require("react-dom/server.browser"), { produce } = require("immer"), { z } = require("zod"), { format, addDays, differenceInDays } = require("date-fns"), _ = require("lodash"), { marked } = require("marked"), { Subject, map, scan } = require("rxjs"), yaml = require("js-yaml");
const h = React.createElement;

const Task = z.object({ id: z.number(), title: z.string().min(1), due: z.coerce.date(), points: z.number().default(1), labels: z.array(z.string()).default([]), body: z.string().optional() });
const createStore = (reducer, state) => { const actions = new Subject(), listeners = new Set(); actions.pipe(scan((s, a) => reducer(s, a), state), map((s) => (state = s))).subscribe(() => listeners.forEach((l) => l(state))); return { dispatch: (a) => actions.next(a), get: () => state, subscribe: (l) => (listeners.add(l), () => listeners.delete(l)) }; };
const reducer = produce((draft, action) => { switch (action.type) { case "add": draft.tasks[action.task.id] = action.task; draft.order.push(action.task.id); break; case "done": { const { [action.id]: task } = draft.tasks; if (task) { task.done = true; draft.stats.done += task.points; } break; } case "move": draft.order.splice(action.to, 0, ...draft.order.splice(action.from, 1)); break; case "label": for (const id of action.ids) draft.tasks[id]?.labels.push(action.label); break; default: throw new TypeError(`unknown ${action.type}`); } });
class Money { #cents; constructor(c) { this.#cents = c; } plus(o) { return new Money(this.#cents + o.#cents); } toString() { return `$${(this.#cents / 100).toFixed(2)}`; } static zero = new Money(0); }
function* pages(items, size) { for (let i = 0; i < items.length; i += size) yield items.slice(i, i + size); }

const Card = ({ task, today }) => h("article", { className: ["card", task.done && "done", ...task.labels].filter(Boolean).join(" ") }, h("h3", null, task.title), h("time", { dateTime: task.due.toISOString() }, format(task.due, "EEE d MMM yyyy")), h("small", null, `${differenceInDays(task.due, today)} days`), task.body ? h("section", { dangerouslySetInnerHTML: { __html: marked.parse(task.body) } }) : null);
const Page = ({ state, page, today }) => h("main", null, h("h1", null, `Page ${page.n + 1}`), page.ids.map((id) => h(Card, { key: id, task: state.tasks[id], today })), h("footer", null, String(page.total)));

module.exports = async function () {
  const today = new Date(2024, 1, 1), store = createStore(reducer, { tasks: {}, order: [], stats: { done: 0 } });
  let updates = 0, rejected = 0;
  const off = store.subscribe(() => updates++);
  for (let i = 0; i < 400; i++) {
    const parsed = Task.safeParse({ id: i, title: i % 25 ? `Task ${i}` : "", due: addDays(today, (i * 13) % 90).toISOString(), points: i % 8 || undefined, body: i % 6 ? undefined : `**Note** ${i}\n\n- a\n- [b](http://c/${i})\n` });
    if (parsed.success) store.dispatch({ type: "add", task: parsed.data }); else rejected++;
  }
  for (let i = 0; i < 150; i++) store.dispatch(i % 3 ? { type: "done", id: i * 2 } : { type: "move", from: i, to: 300 - i });
  store.dispatch({ type: "label", ids: _.range(0, 400, 9), label: "urgent" });
  try { reducer(store.get(), { type: "nope" }); } catch (e) { show("error", e.message); }
  off();
  const state = store.get();
  show("stats", [updates, rejected, state.stats, state.order.length, state.order.slice(0, 12)]);
  const groups = _(state.order).map((id) => state.tasks[id]).groupBy((t) => format(t.due, "yyyy-MM")).mapValues((ts) => ({ n: ts.length, pts: _.sumBy(ts, "points"), first: _.minBy(ts, "due").title })).value();
  show("groups", yaml.dump(groups));
  let n = 0;
  for (const ids of pages(state.order, 60)) { const total = ids.reduce((m, id) => m.plus(new Money(state.tasks[id].points * 125)), Money.zero); show("page", renderToString(h(Page, { state, today, page: { n: n++, ids, total } }))); await null; }
};
