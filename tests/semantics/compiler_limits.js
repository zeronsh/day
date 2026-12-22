const attempt = source => {
  try { return typeof new Function("x", source); } catch (e) { return e.name; }
};
console.log(["function", "SyntaxError", "RangeError"].includes(attempt("return " + "delete ".repeat(100000) + "x")));
console.log(["function", "SyntaxError", "RangeError"].includes(attempt("const z = 1" + "+1".repeat(500000) + "; return z")));
console.log(new Function("const z = 1" + "+1".repeat(150) + "; return z")());
console.log(new Function("const z = 1" + "+1".repeat(400) + "; return () => z")()());
let source = "";
for (const [name, inner] of [["a", "b"], ["b", "c"]]) {
  source += `function ${name}() {`;
  for (let i = 0; i < 33000; i++) source += `let ${name}${i} = x;`;
  source += "return ";
}
source += "function c() { let t = 0;";
for (let i = 0; i < 33000; i++) source += `t += a${i}; t += b${i};`;
source += "return t; } } } return a()()();";
let sum;
try { sum = new Function("x", source)(1); } catch (e) { sum = e.name; }
console.log(sum === 66000 || sum === "SyntaxError");
