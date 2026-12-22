const yaml = require("js-yaml");

module.exports = function () {
  let text = "defaults: &d\n  adapter: postgres\n  opts: {a: 1, b: [x, 'y''z', \"q\\n\\u00e9\"]}\nitems:\n";
  for (let i = 0; i < 1200; i++) text += `  - id: ${i}\n    <<: *d\n    when: 2020-01-${String((i % 28) + 1).padStart(2, "0")}T10:00:00Z\n    ratio: ${i / 7}\n    hex: 0x${i.toString(16)}\n    flag: ${i % 2 ? "yes" : "true"}\n    body: |\n      line one ${i}\n        indented\n    fold: >-\n      a b\n      c\n\n      d\n    none: ~\n`;
  const doc = yaml.load(text);
  show("doc", doc.items.slice(0, 2).concat(doc.items.slice(-1)));
  const out = yaml.dump(doc, { lineWidth: 60, sortKeys: true });
  show("dump", out);
  show("roundtrip", JSON.stringify(yaml.load(out)) === JSON.stringify(doc));
  show("all", yaml.loadAll("a: 1\n---\n- b\n- !!set {x, y}\n...\n").map((d) => JSON.stringify(d)));
  for (const bad of ["a: b: c", "- [1, 2", "a: *nope", "\tx: 1", "a: 1\na: 2"]) try { yaml.load(bad); show("accepted", bad); } catch (e) { show("error", e.message); }
};
