const acorn = require("acorn");
const sources = [require("text:lodash/lodash.js"), require("text:react-dom/cjs/react-dom.development.js"), require("text:underscore/underscore-umd.js")];

module.exports = function () {
  for (const source of sources) {
    const comments = [];
    const tree = acorn.parse(source, { ecmaVersion: 2022, locations: true, onComment: comments });
    const kinds = {};
    let deepest = 0;
    (function walk(node, depth) {
      deepest = Math.max(deepest, depth);
      kinds[node.type] = (kinds[node.type] || 0) + 1;
      for (const key in node) {
        const child = node[key];
        if (Array.isArray(child)) child.forEach((c) => c && c.type && walk(c, depth + 1));
        else if (child && typeof child.type === "string") walk(child, depth + 1);
      }
    })(tree, 0);
    show("kinds", kinds);
    show("shape", [deepest, comments.length, tree.loc.end, tree.body.length]);
  }
  const tokens = [...acorn.tokenizer("let x = `a${b + 1}c`, y = /[/]\\/(?<n>x)/giu, z = 0x1fn ?? a?.b;", { ecmaVersion: "latest" })];
  show("tokens", tokens.map((t) => [t.type.label, t.start, t.end, String(t.value)]));
  for (const bad of ["let let = 1", "a => { return", "'use strict'; with (a) b", "/(?<a>.)(?<a>.)/", "class A { constructor() {} constructor() {} }", "for (const x = 1 of y);", "\"\\u{110000}\""]) {
    try { acorn.parse(bad, { ecmaVersion: "latest" }); show("accepted", bad); } catch (e) { show("error", [e.name, e.message, e.pos, e.loc]); }
  }
};
