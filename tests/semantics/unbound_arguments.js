function name(f) {
  try {
    return String(f());
  } catch (e) {
    return e.name;
  }
}
print(1,name(()=>(0,eval)("arguments.length")));
print(2,name(()=>(0,eval)("typeof arguments")));
print(3,name(()=>(0,eval)("(()=>arguments.length)()")));
print(4,name(function(){return (0,eval)("arguments.length")}));
print(5,name(function(){return eval("arguments.length")}));
print(6,name(function(){return (()=>arguments.length)()}));
print(7,name(function(){return eval("(()=>arguments.length)()")}));
print(8,name(()=>Function("return arguments.length")(1,2)));
print(9, name(function () { return (0, eval)("typeof arguments?.length"); }));
class Early {
  static probe(o) {
    return name(() => class { [o.#m] = 1; #m() {} }) + name(() => class { [o.#g] = 1; get #g() { return 1; } }) + name(() => class { [o.#s = 1] = 1; set #s(v) {} });
  }
}
print(10, Early.probe({}));
print(11, name(() => { let read; class A { [(read = (o) => o.#m, "k")] = 1; #m() { return 5; } } return read(new A())(); }));
print(12, name(() => { class A { [#g in {}] = 1; get #g() { return 1; } } return Object.keys(new A()); }));
