const kind = (f) => { try { f(); return "none"; } catch (e) { return e.name; } };
console.log(kind(() => eval("[".repeat(1e5) + "]".repeat(1e5))), kind(() => Function("(".repeat(1e5) + "1" + ")".repeat(1e5))));
let depth = 0;
const nest = () => { depth++; eval("nest()"); };
console.log(kind(nest), depth > 50);
console.log(kind(() => eval("(")), eval("(((1)))"));
