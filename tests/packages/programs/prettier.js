const prettier = require("prettier/standalone.js");
const plugins = [require("prettier/plugins/babel.js"), require("prettier/plugins/estree.js"), require("prettier/plugins/postcss.js"), require("prettier/plugins/html.js"), require("prettier/plugins/markdown.js"), require("prettier/plugins/typescript.js"), require("prettier/plugins/yaml.js")];
const lodash = require("text:lodash/core.min.js"), signals = require("text:@preact/signals-core/dist/signals-core.js"), yaml = require("text:js-yaml/lib/loader.js");

module.exports = async function () {
  const format = async (name, text, parser, options) => {
    try { show(name, await prettier.format(text, { parser, plugins, ...options })); } catch (e) { show(name + " failed", String(e)); }
  };
  await format("yaml loader", yaml, "babel", { singleQuote: true });
  await format("signals", signals, "babel");
  await format("minified", lodash, "babel", { printWidth: 100 });
  await format("jsx", "const A=({a,...b})=><div className='x' {...b}>{a?<B c={1}/>:null}text that is rather long and should wrap at some point because it exceeds eighty<>f</></div>", "babel");
  await format("ts", "type A<T extends object={}>={[K in keyof T]?:T[K] extends infer U?U:never};abstract class B<T> implements C{private readonly x:number=1;constructor(public y?:string){super()}get z():asserts this is D{return}}enum E{A=1,B='x'} declare module 'm'{export function f(a:number,...b:string[]):void}", "typescript");
  await format("css", "a{color:RED;background:URL(x.png)}@media (max-width:100px){.b>.c~d::before{content:'\\201C';margin:0 auto!important}}", "css");
  await format("scss", "$a:1px;@mixin m($x){width:$x*2;&:hover{color:lighten(red,10%)}}.q{@include m(3px);@extend %p}", "scss");
  await format("html", "<!doctype html><html><head><title>x</title><style>a{b:c}</style><script>let a=1</script></head><body><p>some <b>inline</b> text</p><ul><li>1</li><li>2</li></ul><pre>  keep\n me</pre></body></html>", "html");
  await format("markdown", "Title\n===\n* a\n* b\n    1) c\n\n|a|b|\n|-|-|\n|1|22222|\n\n```js\nlet a=1\n```\n", "markdown");
  await format("yaml", "a:   1\nb: [1,2,   {c: d}]\n# c\ne: |\n  text\n   more\n", "yaml");
  await format("json", '{"a":[1,2,3],"b":{"c":null}}', "json");
  await format("error", "let = = 1", "babel");
};
