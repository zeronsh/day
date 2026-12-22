const { lua, lauxlib, lualib, to_luastring } = require("fengari-web");

module.exports = function () {
  const L = lauxlib.luaL_newstate();
  lualib.luaL_openlibs(L);
  lua.lua_pushjsfunction(L, (L) => { show("lua", lua.lua_tojsstring(L, 1)); return 0; });
  lua.lua_setglobal(L, to_luastring("emit"));
  for (const code of [
    `local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end emit("fib " .. fib(21))`,
    `local n, s = 9000, 0 local sieve = {} for i = 2, n do sieve[i] = true end for i = 2, n do if sieve[i] then s = s + i for j = i * i, n, i do sieve[j] = false end end end emit("sieve " .. s)`,
    `local Point = {} Point.__index = Point function Point.new(x, y) return setmetatable({x = x, y = y}, Point) end function Point:add(o) return Point.new(self.x + o.x, self.y + o.y) end
     local p = Point.new(0, 0) for i = 1, 8000 do p = p:add(Point.new(i, -i / 2)) end emit("points " .. p.x .. " " .. p.y)`,
    `local words, count = {}, 0 for w in ("the quick brown fox jumps over the lazy dog "):rep(120):gmatch("%a+") do words[w] = (words[w] or 0) + 1 count = count + 1 end
     local keys = {} for k in pairs(words) do keys[#keys + 1] = k end table.sort(keys, function(a, b) return words[a] > words[b] or words[a] == words[b] and a < b end) emit(count .. " " .. table.concat(keys, ","))`,
    `local t = {} for i = 1, 2500 do t[i] = (i * 7919) % 10007 end table.sort(t) local parts = {} for i = 1, #t, 100 do parts[#parts + 1] = string.format("%d:%s", i, t[i]) end emit(table.concat(parts, " "))`,
    `local gen = coroutine.wrap(function() for i = 1, 3000 do coroutine.yield(i * i) end end) local s = 0 for i = 1, 3000 do s = (s + gen()) % 65521 end emit("coroutines " .. s)`,
    `local ok = 0 for i = 1, 2000 do if pcall(function(x) if x % 3 == 0 then error({x}) end return x end, i) then ok = ok + 1 end end emit("pcall " .. ok)`,
  ]) if (lauxlib.luaL_dostring(L, to_luastring(code)) !== lua.LUA_OK) show("error", lua.lua_tojsstring(L, -1));
};
