const hljs = require("highlight.js");
const js = require("text:rxjs/dist/bundles/rxjs.umd.js"), css = "a { color: #fff; margin: 0 auto !important }\n@media (min-width: 10px) { .b::before { content: 'x' } }\n", py = "def f(x: int = 1) -> str:\n    \"\"\"doc\"\"\"\n    return f\"{x!r}\" + r'\\d' if x else None  # c\n@dec\nclass A(B): pass\n";

module.exports = function () {
  show("js", hljs.highlight(js.slice(0, 60000), { language: "javascript" }).value);
  show("css", hljs.highlight(css, { language: "css" }).value);
  show("python", hljs.highlight(py.repeat(20), { language: "python" }).value);
  show("auto", [css, py, "SELECT a FROM b WHERE c = 'd';", "<div class=\"a\">x</div>", "package main\nfunc main() { fmt.Println(1) }"].map((s) => { const r = hljs.highlightAuto(s, ["css", "python", "sql", "xml", "go", "javascript", "rust"]); return [r.language, r.relevance, r.value]; }));
  show("count", hljs.listLanguages().length);
};
