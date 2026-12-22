const React = require("react"), { renderToString, renderToStaticMarkup } = require("react-dom/server.browser"), TestRenderer = require("react-test-renderer");
const h = React.createElement;

const Theme = React.createContext("light");
const Item = React.memo(({ item, onPick }) => { const theme = React.useContext(Theme); return h("li", { className: `${theme} ${item.done ? "done" : ""}`, style: { width: item.id, opacity: 0.5, "--x": 1 }, onClick: () => onPick(item.id) }, h("b", null, item.text), item.id % 3 ? null : h("input", { type: "checkbox", defaultChecked: item.done, disabled: true })); });
class Boundary extends React.Component { constructor(p) { super(p); this.state = { error: null }; } static getDerivedStateFromError(error) { return { error }; } componentDidCatch(e) { show("caught", e.message); } render() { return this.state.error ? h("i", null, this.state.error.message) : this.props.children; } }
const Bomb = ({ armed }) => { if (armed) throw new Error("bomb"); return "safe"; };

function App({ items, armed }) {
  const [picked, pick] = React.useState(null);
  const [log, dispatch] = React.useReducer((s, a) => [...s, a], []);
  const done = React.useMemo(() => items.filter((i) => i.done).length, [items]);
  const onPick = React.useCallback((id) => { pick(id); dispatch("pick " + id); }, []);
  const mounted = React.useRef(0);
  React.useEffect(() => { mounted.current++; return () => { mounted.current--; }; }, [items]);
  return h(Theme.Provider, { value: picked === null ? "light" : "dark" }, h("h1", { title: "a\"b<&" }, "Items ", done, "/", items.length, picked !== null && ` picked ${picked}`), h("ul", { id: React.useId() }, items.map((i) => h(Item, { key: i.id, item: i, onPick }))), h(React.Fragment, null, log.join(), h("div", { dangerouslySetInnerHTML: { __html: "<raw>" } })), h(Boundary, null, h(Bomb, { armed })));
}

const step = (f) => { f(); };
module.exports = async function () {
  const make = (n) => Array.from({ length: n }, (_, id) => ({ id, text: `Item <${id}> & co`, done: id % 4 === 0 }));
  const items = make(1000);
  for (let i = 0; i < 8; i++) show("ssr", renderToString(h(App, { items })));
  show("static", renderToStaticMarkup(h(App, { items: make(3) })));
  let root;
  step(() => { root = TestRenderer.create(h(App, { items: make(200) })); });
  for (let round = 0; round < 15; round++) {
    step(() => root.root.findAllByType("li")[round * 3].props.onClick());
    step(() => root.update(h(App, { items: make(200).sort((a, b) => ((a.id * 7 + round) % 200) - ((b.id * 7 + round) % 200)).slice(round), armed: round === 9 })));
  }
  show("tree", root.toJSON());
  for (let i = 0; i < 20; i++) await null;
  step(() => root.unmount());
  show("gone", root.toJSON());
};
