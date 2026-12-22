const terser = require("terser");
const sources = { "underscore.js": require("text:underscore/underscore-umd.js"), "yaml.js": require("text:js-yaml/dist/js-yaml.js") };

module.exports = async function () {
  for (const name in sources) {
    const r = await terser.minify({ [name]: sources[name] }, { compress: { passes: 2, unsafe: true }, mangle: { toplevel: true }, format: { comments: false } });
    show(name, r.code);
  }
  const map = await terser.minify("function add(first, second) { const unused = 1; if (DEBUG) log(first); return first + second; }\nconsole.log(add(1, 2), `x${1 + 1}y`);", { compress: { global_defs: { DEBUG: false } }, sourceMap: { filename: "o.js", url: "o.js.map" }, toplevel: true });
  show("map", [map.code, map.map]);
  const pretty = await terser.minify("var a=function(){return b?c:d},e=class extends f{#g=1;static{h()}get i(){return this.#g}};async()=>{for await(const x of y)z(...x)}", { compress: false, mangle: false, format: { beautify: true } });
  show("pretty", pretty.code);
  try { await terser.minify("let a = ;"); } catch (e) { show("error", [e.name, e.message, e.line, e.col]); }
};
