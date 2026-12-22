console.log("%s is %d years and %i, %f", "Bob", 42.5, 42.9, "1.5");
console.log("%s", "a", "b", { x: 1 }, "c");
console.log("100%", 5); console.log("%", 1); console.log("%%", 1); console.log("%%"); console.log("%s"); console.log("a%sb%sc", 1);
console.log("%o|%O", { a: { b: 1 } }, [1, "x"]); console.log("%j", { a: [1, "q"] }); console.log("%c styled", "color: red");
console.log("%d %i %f", "x", "12px", "3.5z"); console.log("%d %d", 10n, -0); console.log("%i", 10n); console.log("%s %s %s %s", 10n, Symbol("q"), null, undefined);
console.log("%s %%s %s", 1, 2, 3); console.log("%d", "0x10", "%d"); console.log("%i", 1e21); console.log("%j", undefined); console.log("%s", "str", "q'uote"); console.log("%c", "x"); console.log("%c"); console.log("%5d", 3); console.log("%s", true, 1.5);
try { console.log("%s", { toString() { throw 5; } }); } catch (e) { console.log("threw", e); }
