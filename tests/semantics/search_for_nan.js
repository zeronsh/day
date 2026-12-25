const zero = 0, endless = 1 / zero;
const made = [endless - endless, zero / zero, Math.sqrt(-1), -(endless - endless), NaN, Number.NaN, parseFloat("x"), endless * zero, endless % 2];
for (const nan of made) {
	const found = [];
	for (const wanted of made) {
		found.push(
			[nan].includes(wanted),
			[1, 2.5, "a", {}, nan].includes(wanted),
			new Array(40).fill(1).concat(nan).includes(wanted),
			new Array(3).fill(nan).includes(wanted, 1),
			new Float64Array([nan]).includes(wanted),
			new Float32Array([1, nan]).includes(wanted),
			Array.prototype.includes.call({ length: 2, 1: nan }, wanted),
			new Set([nan]).has(wanted),
			new Map([[nan, true]]).get(wanted) === true,
			Object.is(nan, wanted),
			![nan].includes(1),
			[nan].indexOf(wanted) === -1,
			[nan].lastIndexOf(wanted) === -1,
			new Float64Array([nan]).indexOf(wanted) === -1,
			nan !== wanted,
		);
	}
	console.log(found.every((x) => x), found.length);
}
