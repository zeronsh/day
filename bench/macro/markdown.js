const ESCAPES = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" };
const escapeHtml = (s) => s.replace(/[&<>"]/g, (c) => ESCAPES[c]);

function inline(text) {
  return escapeHtml(text)
    .replace(/`([^`]+)`/g, "<code>$1</code>")
    .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>")
    .replace(/\*([^*]+)\*/g, "<em>$1</em>")
    .replace(/\[([^\]]+)\]\(([^)]+)\)/g, (_, label, href) => `<a href="${href}">${label}</a>`);
}

function render(source) {
  const out = [];
  const lines = source.split("\n");
  let paragraph = [], list = null, fence = null;
  const flush = () => {
    if (paragraph.length) out.push(`<p>${inline(paragraph.join(" "))}</p>`);
    paragraph = [];
    if (list) out.push(`<${list.tag}>${list.items.map((i) => `<li>${inline(i)}</li>`).join("")}</${list.tag}>`);
    list = null;
  };
  for (const line of lines) {
    if (fence !== null) {
      if (line.startsWith("```")) {
        out.push(`<pre><code>${escapeHtml(fence.join("\n"))}</code></pre>`);
        fence = null;
      } else fence.push(line);
      continue;
    }
    let m;
    if (line.startsWith("```")) {
      flush();
      fence = [];
    } else if (line.trim() === "") {
      flush();
    } else if ((m = /^(#{1,6})\s+(.*)$/.exec(line))) {
      flush();
      out.push(`<h${m[1].length}>${inline(m[2])}</h${m[1].length}>`);
    } else if ((m = /^(?:([-*])|(\d+)\.)\s+(.*)$/.exec(line))) {
      const tag = m[1] ? "ul" : "ol";
      if (paragraph.length || (list && list.tag !== tag)) flush();
      list ??= { tag, items: [] };
      list.items.push(m[3]);
    } else if (list) {
      list.items[list.items.length - 1] += " " + line.trim();
    } else {
      paragraph.push(line.trim());
    }
  }
  flush();
  return out.join("\n");
}

const DOCUMENT = `# Title with *emphasis*

Some text with **bold words**, a [link](http://example.com/?a=1&b=2) and \`inline <code>\`.
It continues on a second line, with "quotes" & ampersands.

## List of things

- first item
- second item with **strong** text
  continued here
- third *item*

1. one
2. two [again](#anchor)

\`\`\`
if (a < b && c > d) {
  return "x";
}
\`\`\`

### Closing

Last paragraph, nothing special about it but long enough to look like prose in a real document.
`;

function main() {
  let length = 0;
  const source = DOCUMENT.repeat(4);
  for (let i = 0; i < 1050; i++) length += render(source).length;
  return length;
}

const expected = 2817150;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
