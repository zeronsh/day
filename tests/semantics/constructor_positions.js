function at(f) {
  try {
    f();
  } catch (e) {
    const [, line, column] = /:(\d+):(\d+)/.exec(e.stack.split("\n")[1]);
    return `${e.message} ${line}:${column}`;
  }
}

class Above {

  constructor() {

    missing();
  }
}
class Below {
  field = missing();


  constructor() {}
}
class Callee {
  field = (this.gone());

  constructor() {}
}
class Derived extends Object {

  field = missing();
  constructor() {
    super();
  }
}
class Late extends Object {
  constructor() {
    super();
    this.gone.deeper;
  }
  field = 1;
}
const make = () => class {
  static start = at(() => missing());
  constructor(o) { o.x(); }
};
print(at(() => new Above()));
print(at(() => new Below()));
print(at(() => new Callee()));
print(at(() => new Derived()));
print(at(() => new Late()));
print(at(() => new (make())({})), make().start);
print(Above.toString().split("\n").length, Below.toString().slice(0, 13));
