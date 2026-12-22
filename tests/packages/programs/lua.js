const { lua, lauxlib, lualib, to_luastring } = require("fengari-web");

module.exports = function () {
  const L = lauxlib.luaL_newstate(), out = [];
  lualib.luaL_openlibs(L);
  lua.lua_pushjsfunction(L, (L) => { out.push(lua.lua_tojsstring(L, 1)); return 0; });
  lua.lua_setglobal(L, to_luastring("emit"));
  const run = (code) => { if (lauxlib.luaL_dostring(L, to_luastring(code)) !== lua.LUA_OK) { out.push("error: " + lua.lua_tojsstring(L, -1)); lua.lua_pop(L, 1); } };
  run(`local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end emit("fib " .. fib(19))`);
  run(`local t = {} for i = 1, 2000 do t[i] = (i * 7919) % 1009 end table.sort(t) emit(table.concat({t[1], t[500], t[2000]}, ","))
       local s = 0 for k, v in ipairs(t) do s = s + v end emit(tostring(s))`);
  run(`local Animal = {} Animal.__index = Animal
       function Animal.new(name) return setmetatable({name = name}, Animal) end
       function Animal:speak() return self.name .. "!" end
       local Dog = setmetatable({}, {__index = Animal}) Dog.__index = Dog
       function Dog.new(n) local d = Animal.new(n) return setmetatable(d, Dog) end
       function Dog:speak() return "dog " .. Animal.speak(self) end
       emit(Dog.new("rex"):speak())`);
  run(`local co = coroutine.wrap(function(a) for i = 1, 5 do a = a + coroutine.yield(a * i) end return "end" end)
       local r = {} for i = 1, 6 do r[#r + 1] = tostring(co(i)) end emit(table.concat(r, " "))`);
  run(`local text = ("the quick brown fox "):rep(50) local n = {} for w in text:gmatch("%a+") do n[w] = (n[w] or 0) + 1 end
       emit(n.quick .. " " .. text:gsub("(%w+) (%w+)", "%2 %1", 2):sub(1, 30) .. " " .. string.format("%5.2f|%-5d|%x|%q", 3.14159, 42, 255, "a\\nb"))`);
  run(`local mt = {__add = function(a, b) return a.v + b.v end, __eq = function() return true end, __lt = function(a, b) return a.v < b.v end, __call = function(self, x) return self.v * x end, __tostring = function(s) return "<" .. s.v .. ">" end, __len = function() return 77 end}
       local a, b = setmetatable({v = 3}, mt), setmetatable({v = 4}, mt) emit(table.concat({a + b, tostring(a == b), tostring(a < b), a(5), tostring(a), #b}, " "))`);
  run(`emit(tostring(7 // 2) .. " " .. tostring(-7 // 2) .. " " .. tostring(7 % -3) .. " " .. tostring(2^10) .. " " .. tostring(1 / 0) .. " " .. tostring(5 & 3 | 8 ~ 1) .. " " .. tostring(1 << 31) .. " " .. tostring(math.maxinteger) .. " " .. tostring(3 | 0) .. " " .. tostring(10 / 2))`);
  run(`local ok, e = pcall(function() local x = nil; return x.y end) emit(tostring(ok) .. " " .. e) local ok, e = pcall(error, {code = 5}) emit(tostring(e.code))
       goto done emit("skipped") ::done:: emit(select("#", 1, nil, nil) .. " " .. tostring(select(-1, 1, 2, 3)))`);
  run(`local N, c = 7, 0 local function ok(b, r, col) for i = 1, r - 1 do if b[i] == col or math.abs(b[i] - col) == r - i then return false end end return true end
       local function place(b, r) if r > N then c = c + 1 return end for col = 1, N do if ok(b, r, col) then b[r] = col place(b, r + 1) end end end place({}, 1) emit("queens " .. c)`);
  run(`return 1 +`);
  run(`error("custom")`);
  run(`local s = {} for i = 1, 300 do s[#s + 1] = string.char(65 + i % 26) end emit(#table.concat(s) .. " " .. load("return ...")(9) .. " " .. type(next) .. " " .. tostring(rawequal(s, s)) .. " " .. table.concat({table.unpack({1, 2, 3}, 2)}, ","))`);
  out.forEach((line, i) => show("lua " + i, line));
};
