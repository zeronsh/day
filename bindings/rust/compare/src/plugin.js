let calls = 0
class Greeting {
	constructor(name) { this.name = name }
	text() { return `${host.read('motto.txt')}, ${this.name}! (${++calls})` }
}
globalThis.greet = name => {
	host.log('greeting ' + name)
	host.store('greetings', calls + 1)
	return new Greeting(name).text()
}
globalThis.add = (a, b) => a + b
globalThis.echo = text => text
globalThis.touch = item => { item.count += 1; return item }
globalThis.callHost = n => { let s = 0; for (let i = 0; i < n; i++) s = host.add(s, 1); return s }
globalThis.textHost = n => { let s = 0; for (let i = 0; i < n; i++) s += host.size('some text'); return s }
globalThis.kernels = {
	calls() { const fib = n => n < 2 ? n : fib(n - 1) + fib(n - 2); return fib(27) },
	fields() {
		const bodies = []
		for (let i = 0; i < 5; i++) bodies.push({ x: i, y: i * 2, z: i * 3, vx: 0, vy: 0, vz: 0, mass: 1 + i })
		for (let step = 0; step < 6000; step++) {
			for (let i = 0; i < 5; i++) {
				const a = bodies[i]
				for (let j = i + 1; j < 5; j++) {
					const b = bodies[j], dx = a.x - b.x, dy = a.y - b.y, dz = a.z - b.z
					const d = dx * dx + dy * dy + dz * dz + 0.01, m = 0.001 / (d * Math.sqrt(d))
					a.vx -= dx * b.mass * m; a.vy -= dy * b.mass * m; a.vz -= dz * b.mass * m
					b.vx += dx * a.mass * m; b.vy += dy * a.mass * m; b.vz += dz * a.mass * m
				}
			}
			for (const b of bodies) { b.x += b.vx * 0.001; b.y += b.vy * 0.001; b.z += b.vz * 0.001 }
		}
		return Math.floor(bodies[0].x * 1e6)
	},
	arrays() {
		const list = []
		let seed = 42
		for (let i = 0; i < 20000; i++) { seed = (seed * 16807) % 2147483647; list.push(seed % 10007) }
		list.sort((a, b) => a - b)
		let sum = 0
		for (let i = 0; i < list.length; i += 7) sum += list[i] * (i % 3)
		return sum
	},
	strings() {
		const parts = []
		for (let i = 0; i < 20000; i++) parts.push('item' + i % 1000)
		const text = parts.join(',')
		let hash = 0
		for (let i = 0; i < text.length; i++) hash = (hash * 31 + text.charCodeAt(i)) % 1000003
		return hash + text.split(',').length
	},
	maps() {
		const counts = {}
		for (let i = 0; i < 60000; i++) { const key = 'k' + (i * 7919) % 5000; counts[key] = (counts[key] || 0) + 1 }
		let sum = 0
		for (const key in counts) sum += counts[key] * key.length
		return sum
	},
	methods() {
		class Shape { constructor(s) { this.s = s } area() { return 0 } }
		class Square extends Shape { area() { return this.s * this.s } }
		class Circle extends Shape { area() { return this.s * 3 } }
		const shapes = []
		for (let i = 0; i < 1000; i++) shapes.push(i % 2 ? new Square(i) : new Circle(i))
		let sum = 0
		for (let r = 0; r < 200; r++) for (let i = 0; i < shapes.length; i++) sum += shapes[i].area() % 7
		return sum
	},
}
