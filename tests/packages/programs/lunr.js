const lunr = require("lunr");

module.exports = function () {
  const words = "search engine index token stemming connection connected running runner nation national relational conditional hopeful goodness electrical adjustment dependent irritant replacement activation happily possibly".split(" ");
  const docs = Array.from({ length: 700 }, (_, i) => ({ id: "d" + i, title: words[i % words.length] + " " + words[(i * 7) % words.length], body: Array.from({ length: 25 }, (_, j) => words[(i * j + j * j) % words.length]).join(" ") }));
  const index = lunr(function () { this.ref("id"); this.field("title", { boost: 10 }); this.field("body"); this.metadataWhitelist = ["position"]; for (const d of docs) this.add(d, { boost: d.id === "d5" ? 3 : 1 }); });
  for (const q of ["search", "connect*", "+running -nation", "title:goodness^5 hopeful", "irritent~1", "national relational", "*ness", "zzz"]) { const r = index.search(q); show(q, [r.length, r.slice(0, 4).map((x) => [x.ref, x.score.toFixed(6), Object.keys(x.matchData.metadata)])]); }
  const text = JSON.stringify(index), again = lunr.Index.load(JSON.parse(text));
  show("index", text);
  show("reload", JSON.stringify(again.search("hopeful electrical")) === JSON.stringify(index.search("hopeful electrical")));
  show("stems", words.map((w) => lunr.stemmer(new lunr.Token(w)).toString()));
  try { index.search("foo:bar"); } catch (e) { show("bad", [e.name, e.message]); }
};
