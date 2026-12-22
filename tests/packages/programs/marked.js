const { marked, Lexer } = require("marked");

module.exports = function () {
  const part = "# Title *with* `code`\n\nParagraph with **bold _nested_**, a [link](http://x.y/?a=1&b=2 \"t\"), ![img](a.png), <b>html</b> & entity &copy; auto http://example.com/x_y.\nSecond line  \nbroken by two spaces \\* escaped.\n\n- one\n- two\n  1. nested\n  2. list\n\n     para in item\n- [x] done\n- [ ] todo\n\n> quote\n> - with list\n>\n> ```js\n> const a = 1 < 2;\n> ```\n\n| a | b |\n|:--|--:|\n| 1 | `x|y` |\n| ~~s~~ | **t** |\n\n```html\n<div class=\"a\">&amp;</div>\n```\n\n    indented code\n\n***\n\nTerm[^1] <!-- comment -->\n\nSetext\n======\n\n<table><tr><td>raw</td></tr></table>\n\n[ref]: http://ref.example 'Ref'\nUse [ref] and [text][ref].\n\n";
  let text = "";
  for (let i = 0; i < 80; i++) text += part.replace("Title", "Title " + i);
  for (let i = 0; i < 3; i++) show("html", marked.parse(text));
  show("part", marked.parse(part));
  const counts = {};
  marked.walkTokens(new Lexer().lex(text), (t) => { counts[t.type] = (counts[t.type] || 0) + 1; });
  show("tokens", counts);
  marked.use({ renderer: { heading({ tokens, depth }) { return `<h${depth} class="x">${this.parser.parseInline(tokens)}</h${depth}>\n`; } } });
  show("custom", marked.parse(part.slice(0, 200)));
  show("inline", marked.parseInline("a **b** `c` ~~d~~"));
};
