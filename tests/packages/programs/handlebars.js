const Handlebars = require("handlebars/dist/handlebars.js");

module.exports = function () {
  Handlebars.registerHelper("upper", (s) => String(s).toUpperCase());
  Handlebars.registerHelper("wrap", function (tag, options) { return new Handlebars.SafeString(`<${tag}>${options.fn(this)}</${tag}>`); });
  Handlebars.registerPartial("row", "<tr><td>{{id}}</td><td>{{upper name}}</td>{{#if tags}}<td>{{#each tags}}{{this}}{{#unless @last}}, {{/unless}}{{/each}}</td>{{else}}<td>-</td>{{/if}}</tr>\n");
  const source = "{{!-- c --}}<h1>{{title}}</h1>{{{raw}}}\n<table>{{#each rows}}{{> row}}{{/each}}</table>{{#with owner}}{{#wrap 'b'}}{{first}} {{last}} of {{../title}}{{/wrap}}{{/with}}{{lookup map 'k'}}{{#each map as |v k|}}{{k}}={{v}};{{/each}}";
  const rows = [];
  for (let i = 0; i < 1500; i++) rows.push({ id: i, name: "n<" + i + ">", tags: i % 3 ? ["a" + i, "b&"] : [] });
  const template = Handlebars.compile(source);
  for (let i = 0; i < 12; i++) show("page", template({ title: "T & \"q\" " + i, raw: "<i>raw</i>", rows, owner: { first: "A", last: "B" }, map: { k: 1, z: "<" } }));
  for (let i = 0; i < 60; i++) show("compile", Handlebars.compile(source.replace("title", "t" + i))({ ["t" + i]: i, rows: [] }));
  show("precompiled", Handlebars.precompile("{{#if a}}x{{else}}{{b.c}}{{/if}}"));
  show("ast", Handlebars.parse("{{foo bar baz=1 q=\"s\"}} t"));
  for (const bad of ["{{#if a}}", "{{a b", "{{/x}}", "{{nohelper 1}}"]) try { Handlebars.compile(bad)({}); } catch (e) { show("error", e.message); }
};
