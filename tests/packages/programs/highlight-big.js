const hljs = require("highlight.js");
const js = require("text:rxjs/dist/bundles/rxjs.umd.js"), ts = require("tree:rxjs/src/internal/observable");

module.exports = function () {
  show("javascript", hljs.highlight(js, { language: "javascript" }).value);
  show("typescript", hljs.highlight(Object.values(ts).join("\n"), { language: "typescript" }).value);
  show("markdown", hljs.highlight(Object.values(ts).join("\n").replace(/^ *\* /gm, ""), { language: "markdown" }).value);
};
