const at = f => { try { f(); } catch (e) { return e.stack.split("\n")[1].match(/\d+:\d+/)[0]; } };
/* é😀中 */ const a = () => { null.x }, b = () => { "é😀中"; null.x }, c = () => { null.x };
const d = () => { null.x }; /* é */ const e = () => { null.x };
console.log(at(a), at(b), at(c), at(b), at(a), at(c), at(c));
console.log(at(d), at(e), at(d), at(b), at(e), at(a));
