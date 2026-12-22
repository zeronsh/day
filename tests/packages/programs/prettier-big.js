const prettier = require("prettier/standalone.js");
const plugins = [require("prettier/plugins/babel.js"), require("prettier/plugins/estree.js"), require("prettier/plugins/typescript.js"), require("prettier/plugins/postcss.js"), require("prettier/plugins/markdown.js")];
const underscore = require("text:underscore/underscore-umd-min.js"), source = require("tree:rxjs/src/internal/observable");

module.exports = async function () {
  const format = async (name, text, parser, options) => show(name, await prettier.format(text, { parser, plugins, ...options }));
  await format("underscore", underscore, "babel", { printWidth: 100 });
  await format("rxjs", Object.values(source).map((s, i) => s.replace(/^import .*$/gm, "").replace(/^export /gm, `/* ${i} */ export `)).join("\n"), "typescript", { singleQuote: true });
  await format("css", Array.from({ length: 300 }, (_, i) => `.c${i}>a:hover,#d${i} b::before{color:#${(i * 7919 % 4096).toString(16).padStart(3, "0")};margin:0 ${i}px calc(1px*${i}) auto;background:url(a${i}.png) no-repeat,linear-gradient(to right,rgba(0,0,0,.${i}),transparent)}@media (min-width:${i}px){.e{display:none}}`).join(""), "css");
  await format("markdown", Array.from({ length: 80 }, (_, i) => `Heading ${i}\n===\n\n* item *one* and __two__ with \`code ${i}\`\n* [link](http://x.y/${i} "t")\n    1) nested\n\n|a|b|\n|-|:-:|\n|${i}|${i * i}|\n\nSome longer text that goes on, with a hard  \nbreak and <b>html</b>.\n`).join("\n"), "markdown", { proseWrap: "always" });
};
