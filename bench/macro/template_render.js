const compiled = new Map();

function tokenize(source) {
  const tokens = [];
  let at = 0;
  while (at < source.length) {
    const open = source.indexOf("{{", at);
    if (open < 0) break;
    if (open > at) tokens.push({ type: "text", value: source.slice(at, open) });
    const close = source.indexOf("}}", open);
    tokens.push({ type: "tag", value: source.slice(open + 2, close).trim() });
    at = close + 2;
  }
  if (at < source.length) tokens.push({ type: "text", value: source.slice(at) });
  return tokens;
}

function lookup(path) {
  const parts = path.split(".");
  return (scope) => {
    let value;
    for (let s = scope; s !== null; s = s.parent) {
      if (parts[0] in s.values) {
        value = s.values[parts[0]];
        break;
      }
    }
    for (let i = 1; i < parts.length && value != null; i++) value = value[parts[i]];
    return value;
  };
}

const filters = {
  upper: (v) => String(v).toUpperCase(),
  money: (v) => "$" + v.toFixed(2),
  escape: (v) => String(v).split("&").join("&amp;").split("<").join("&lt;"),
};

function parse(tokens, stop) {
  const nodes = [];
  while (tokens.length > 0) {
    const token = tokens.shift();
    if (token.type === "text") {
      nodes.push(() => token.value);
      continue;
    }
    const [word, ...args] = token.value.split(/\s+/);
    if (word === stop) return nodes;
    if (word === "each") {
      const [name, , path] = args;
      const get = lookup(path);
      const body = parse(tokens, "end");
      nodes.push((scope) => {
        let out = "";
        const list = get(scope) ?? [];
        for (let i = 0; i < list.length; i++) out += run(body, { parent: scope, values: { [name]: list[i], index: i } });
        return out;
      });
    } else if (word === "if") {
      const get = lookup(args[0]);
      const body = parse(tokens, "end");
      nodes.push((scope) => (get(scope) ? run(body, scope) : ""));
    } else {
      const [path, ...chain] = token.value.split("|").map((s) => s.trim());
      const get = lookup(path);
      const apply = chain.map((name) => filters[name]);
      nodes.push((scope) => apply.reduce((v, f) => f(v), get(scope)));
    }
  }
  return nodes;
}

function run(nodes, scope) {
  let out = "";
  for (const node of nodes) out += node(scope);
  return out;
}

function render(source, values) {
  let nodes = compiled.get(source);
  if (nodes === undefined) compiled.set(source, (nodes = parse(tokenize(source))));
  return run(nodes, { parent: null, values });
}

function main() {
  const page = `<h1>{{ title | escape | upper }}</h1><ul>{{ each item in items }}<li class="{{ if item.sale }}sale{{ end }}">{{ index }}: {{ item.name | escape }} {{ item.price | money }}{{ each tag in item.tags }} #{{ tag }}{{ end }}</li>{{ end }}</ul>`;
  const items = Array.from({ length: 60 }, (_, i) => ({
    name: "Item <" + i + "> & co",
    price: i * 1.5,
    sale: i % 4 === 0,
    tags: ["t" + (i % 3), "x"],
  }));
  let length = 0;
  for (let i = 0; i < 950; i++) length += render(page, { title: "Shop & <more> " + i, items }).length;
  compiled.clear();
  for (let i = 0; i < 500; i++) length += render(page + i, { title: "t", items: [] }).length;
  return length;
}

const expected = 3331030;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
