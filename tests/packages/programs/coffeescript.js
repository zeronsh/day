const { CoffeeScript } = require("coffeescript/lib/coffeescript-browser-compiler-legacy/coffeescript.js");

module.exports = function () {
  const source = `
class Animal
  constructor: (@name, {@legs = 4, sound} = {}) ->
    @sound = sound ? 'silence'
  speak: (times = 1) -> ("#{@name} says #{@sound}" for i in [0...times]).join '; '
  @create: (args...) -> new this args...
class Dog extends Animal
  constructor: (name) -> super name, sound: 'woof'
  speak: -> super(2) + '!'
square = (x) -> x * x
cubes = (square(n) * n for n in [1..10] when n % 2 is 0)
table = {}
table[k] = v for own k, v of {a: 1, b: 2, c: 3}
fizz = (n) -> switch
  when n % 15 is 0 then 'FizzBuzz'
  when n % 3 is 0 then 'Fizz'
  when n % 5 is 0 then 'Buzz'
  else n
[first, ..., last] = (fizz n for n in [1..20])
text = """
  block #{first}
    indented #{last}
"""
regex = /// ^ (\\\\d+) # digits
  [a-z]* $ ///i
result = try undefinedFn() catch e then e.name
gen = -> yield i for i in [1..3]
{x, y: {z = 5} = {}} = x: 1
a = b?.c?.d ? 'none'
loop
  break if (counter = (counter ? 0) + 1) > 5
return [new Dog('Rex').speak(), Animal.create('Cat', legs: 3).legs, cubes, table, text, regex.test('12ab'), result, Array.from(gen()), x, z, a, counter, 3 in [1, 2, 3], 'a' of table, not (1 < 2 < 1)]
`;
  const js = CoffeeScript.compile(source, { bare: true });
  show("js", js);
  show("run", new Function(js)());
  for (let i = 0; i < 6; i++) CoffeeScript.compile(source.replace(/Dog/g, "Dog" + i), { bare: true });
  show("tokens", CoffeeScript.tokens("f = (a, b) -> a + b if a?").map((t) => t[0] + ":" + t[1]).join(" "));
  show("ast", CoffeeScript.compile("x = 1 + y ** 2", { ast: true }));
  const mapped = CoffeeScript.compile("a = 1\nb = -> a", { sourceMap: true });
  show("map", mapped.v3SourceMap);
  for (const bad of ["a = (", "x = 'abc", "if", "class A\n  constructor: => 1", "a b c d,", "  x\n y"]) try { show("bad", CoffeeScript.compile(bad)); } catch (e) { show("bad", e.toString()); }
};
