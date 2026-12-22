function leave(depth, ...values) { return depth ? leave(depth - 1, values, depth, {}) : values.length; }
const kept = [];
for (let i = 0; i < 120000; i++) {
	const text = "k" + i;
	const o = { extra: i };
	const p = { a: text, b: i, c: [i] };
	leave(3, text, o);
	if (i % 100 === 0) kept.push(o, p);
}
let sum = 0;
for (const o of kept) sum += o.extra ?? o.a.length + o.b + o.c[0];
console.log(kept.length, sum);
