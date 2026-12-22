const esprima = require("esprima");
const sources = [require("text:lodash/lodash.js"), require("text:moment/moment.js"), require("text:bignumber.js/bignumber.js")];

module.exports = function () {
  for (const source of sources) {
    let nodes = 0;
    const tree = esprima.parseScript(source, { range: true, loc: true, comment: true, tokens: true }, (node, meta) => { nodes += meta.end.offset - meta.start.offset; });
    show("script", [nodes, tree.tokens.length, tree.comments.length, tree.range]);
    show("tree", JSON.stringify(tree.body.slice(0, 3), (k, v) => (v instanceof RegExp ? String(v) : v)));
  }
  show("tokens", esprima.tokenize("var a = b / c / /d/g.exec(`x${1}`)", { loc: true }));
  for (const bad of ["var 1a", "return", "a b", "({ a: 1, get })", "for (;;"]) try { esprima.parseScript(bad); } catch (e) { show("error", [e.message, e.index, e.lineNumber, e.column]); }
  show("tolerant", esprima.parseScript("'use strict'; var a = 010;", { tolerant: true }).errors.map(String));
};
