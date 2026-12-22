local calls = 0
local Greeting = {}
Greeting.__index = Greeting
function Greeting.new(name) return setmetatable({ name = name }, Greeting) end
function Greeting:text()
	calls += 1
	return `{host.read("motto.txt")}, {self.name}! ({calls})`
end
function greet(name)
	host.log("greeting " .. name)
	host.store("greetings", calls + 1)
	return Greeting.new(name):text()
end
function add(a, b) return a + b end
function echo(text) return text end
function touch(item) item.count += 1; return item end
function callHost(n) local s = 0; for i = 1, n do s = host.add(s, 1) end; return s end
function textHost(n) local s = 0; for i = 1, n do s += host.size("some text") end; return s end
kernels = {}
function kernels.calls()
	local function fib(n) if n < 2 then return n end; return fib(n - 1) + fib(n - 2) end
	return fib(27)
end
function kernels.fields()
	local bodies = {}
	for i = 0, 4 do table.insert(bodies, { x = i, y = i * 2, z = i * 3, vx = 0, vy = 0, vz = 0, mass = 1 + i }) end
	for step = 1, 6000 do
		for i = 1, 5 do
			local a = bodies[i]
			for j = i + 1, 5 do
				local b = bodies[j]
				local dx, dy, dz = a.x - b.x, a.y - b.y, a.z - b.z
				local d = dx * dx + dy * dy + dz * dz + 0.01
				local m = 0.001 / (d * math.sqrt(d))
				a.vx -= dx * b.mass * m; a.vy -= dy * b.mass * m; a.vz -= dz * b.mass * m
				b.vx += dx * a.mass * m; b.vy += dy * a.mass * m; b.vz += dz * a.mass * m
			end
		end
		for _, b in bodies do b.x += b.vx * 0.001; b.y += b.vy * 0.001; b.z += b.vz * 0.001 end
	end
	return math.floor(bodies[1].x * 1e6)
end
function kernels.arrays()
	local list = {}
	local seed = 42
	for i = 1, 20000 do seed = (seed * 16807) % 2147483647; table.insert(list, seed % 10007) end
	table.sort(list, function(a, b) return a < b end)
	local sum = 0
	for i = 0, #list - 1, 7 do sum += list[i + 1] * (i % 3) end
	return sum
end
function kernels.strings()
	local parts = {}
	for i = 0, 19999 do table.insert(parts, "item" .. i % 1000) end
	local text = table.concat(parts, ",")
	local hash = 0
	for i = 1, #text do hash = (hash * 31 + string.byte(text, i)) % 1000003 end
	return hash + #string.split(text, ",")
end
function kernels.maps()
	local counts = {}
	for i = 0, 59999 do local key = "k" .. (i * 7919) % 5000; counts[key] = (counts[key] or 0) + 1 end
	local sum = 0
	for key, count in counts do sum += count * #key end
	return sum
end
function kernels.methods()
	local Square, Circle = {}, {}
	Square.__index = Square
	Circle.__index = Circle
	function Square:area() return self.s * self.s end
	function Circle:area() return self.s * 3 end
	local shapes = {}
	for i = 0, 999 do table.insert(shapes, setmetatable({ s = i }, if i % 2 == 1 then Square else Circle)) end
	local sum = 0
	for r = 1, 200 do for i = 1, #shapes do sum += shapes[i]:area() % 7 end end
	return sum
end
