let greeted = 0

function greet(name) {
	log(`greeting ${name}`)
	return `${read('motto')}, ${name}! (${++greeted})`
}

function peek(name) {
	return read(name)
}

function spin() {
	for (;;) {
		try {
			for (;;);
		} catch {}
	}
}

function hoard() {
	const all = []
	for (;;) all.push(new Array(1000).fill(all.length))
}
