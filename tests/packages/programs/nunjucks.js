const nunjucks = require("nunjucks/browser/nunjucks.js");

module.exports = function () {
  const files = {
    "base.html": "<title>{% block title %}Base{% endblock %}</title>{% block body %}{% endblock %}{% include 'foot.html' ignore missing %}{% include 'none.html' ignore missing %}",
    "foot.html": "<footer>{{ year }}</footer>",
    "macros.html": "{% macro field(name, value='', type='text') %}<input name=\"{{ name }}\" value=\"{{ value | escape }}\" type=\"{{ type }}\">{% endmacro %}{% set version = 3 %}",
    "page.html": "{% extends 'base.html' %}{% import 'macros.html' as m %}{% from 'macros.html' import field as f %}{% block title %}{{ super() }} - {{ title | title }}{% endblock %}{% block body %}{% for u in users | sort(false, false, 'name') %}{% if loop.first %}<ul>{% endif %}<li class=\"{{ loop.cycle('a', 'b') if loop.cycle else loop.index0 % 2 }}\">{{ loop.index }}/{{ loop.length }} {{ u.name }}{{ ' (admin)' if u.admin }} {{ u.tags | join(', ') | upper }}</li>{% if loop.last %}</ul>{% endif %}{% else %}none{% endfor %}{{ m.field('q', '<\"x\">') }}{{ f('p', type='password') }}{{ m.version }}{% endblock %}",
  };
  const Loader = nunjucks.Loader.extend({ getSource: (name) => (files[name] ? { src: files[name], path: name, noCache: false } : null) });
  const env = new nunjucks.Environment(new Loader(), { autoescape: true, throwOnUndefined: false });
  env.addFilter("money", (n, c = "$") => c + n.toFixed(2));
  env.addGlobal("year", 2024);
  const users = Array.from({ length: 200 }, (_, i) => ({ name: "u" + (i * 37) % 200, admin: i % 9 === 0, tags: ["t" + i, "<x>"] }));
  show("page", env.render("page.html", { title: "hello world", users }));
  const s = (t, c) => { try { return env.renderString(t, c); } catch (e) { return e.name + ": " + e.message; } };
  show("expressions", ["{{ 1 + 2 * 3 // 2 ** 2 }}", "{{ [3,1,2] | sort | last }}", "{{ {a: 1, 'b': [2]}.b[0] }}", "{{ x is defined }} {{ y is odd }}", "{{ 'abc'[1] }}{{ 'a' in 'cat' }}", "{{ price | money('€') }}", "{% set a, b = 1, 2 %}{{ a ~ b }}", "{{ '<b>' }}{{ '<b>' | safe }}", "{% raw %}{{ no }}{% endraw %}", "{% for k, v in {p: 1, q: 2} %}{{ k }}={{ v }};{% endfor %}", "{%- if not x and y >= 3 -%} yes {%- endif %}", "{% call(z) m(2) %}[{{ z }}]{% endcall %}", "{{ range(1, 10, 3) }}", "{{ 'a b c' | replace(' ', '-') | capitalize | center(11) }}", "{{ [1,2,3,4,5] | batch(2) | dump }}", "{{ items | groupby('t') | dump }}", "{{ 3.14159 | round(2) }} {{ 'a,b' | wordcount }} {{ 'long text here' | truncate(8) }}", "{% switch y %}{% case 3 %}three{% default %}other{% endswitch %}", "{{ missing.deep.path }}|{{ foo() }}", "{% if %}", "{{ 1 + }}", "{% for x in y %}"].map((t) => s(t, { y: 3, price: 5, items: [{ t: "a", v: 1 }, { t: "b" }, { t: "a", v: 2 }] })));
  show("compiled", nunjucks.precompileString ? nunjucks.precompileString(files["page.html"], { name: "p", env }) : "none");
  let n = 0;
  for (let i = 0; i < 25; i++) n += env.render("page.html", { title: "r" + i, users }).length;
  show("repeat", n);
};
