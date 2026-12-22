const REQUIRED = 0, STRONG_DEFAULT = 3, NORMAL = 4, WEAK_DEFAULT = 6, WEAKEST = 7;
const NONE = 0, FORWARD = 1, BACKWARD = 2;

class Variable {
  constructor(name, value) {
    this.name = name;
    this.value = value;
    this.constraints = [];
    this.determinedBy = null;
    this.mark = 0;
    this.walk = WEAKEST;
    this.stay = true;
  }
  add(c) {
    this.constraints.push(c);
  }
  remove(c) {
    const at = this.constraints.indexOf(c);
    if (at >= 0) this.constraints.splice(at, 1);
    if (this.determinedBy === c) this.determinedBy = null;
  }
}

class Constraint {
  constructor(strength) {
    this.strength = strength;
  }
  attach(planner) {
    this.connect();
    planner.addIncremental(this);
  }
  isInput() {
    return false;
  }
  satisfy(mark, planner) {
    this.choose(mark);
    if (!this.satisfied()) {
      if (this.strength === REQUIRED) throw new Error("unsatisfiable required constraint");
      return null;
    }
    this.markInputs(mark);
    const out = this.output();
    const overridden = out.determinedBy;
    if (overridden !== null) overridden.unsatisfy();
    out.determinedBy = this;
    if (!planner.propagate(this, mark)) throw new Error("cycle");
    out.mark = mark;
    return overridden;
  }
}

class Unary extends Constraint {
  constructor(planner, target, strength) {
    super(strength);
    this.target = target;
    this.active = false;
    this.attach(planner);
  }
  connect() {
    this.target.add(this);
    this.active = false;
  }
  disconnect() {
    this.target.remove(this);
    this.active = false;
  }
  choose(mark) {
    this.active = this.target.mark !== mark && this.strength < this.target.walk;
  }
  satisfied() {
    return this.active;
  }
  unsatisfy() {
    this.active = false;
  }
  output() {
    return this.target;
  }
  markInputs() {}
  inputsKnown() {
    return true;
  }
  recalculate() {
    this.target.walk = this.strength;
    this.target.stay = !this.isInput();
    if (this.target.stay) this.execute();
  }
}

class Stay extends Unary {
  execute() {}
}

class Edit extends Unary {
  isInput() {
    return true;
  }
  execute() {}
}

class Binary extends Constraint {
  constructor(left, right, strength) {
    super(strength);
    this.left = left;
    this.right = right;
    this.direction = NONE;
  }
  connect() {
    this.left.add(this);
    this.right.add(this);
    this.direction = NONE;
  }
  disconnect() {
    this.left.remove(this);
    this.right.remove(this);
    this.direction = NONE;
  }
  choose(mark) {
    const { left, right, strength } = this;
    if (left.mark === mark) {
      this.direction = right.mark !== mark && strength < right.walk ? FORWARD : NONE;
    } else if (right.mark === mark) {
      this.direction = strength < left.walk ? BACKWARD : NONE;
    } else if (left.walk > right.walk) {
      this.direction = strength < left.walk ? BACKWARD : NONE;
    } else {
      this.direction = strength < right.walk ? FORWARD : NONE;
    }
  }
  satisfied() {
    return this.direction !== NONE;
  }
  unsatisfy() {
    this.direction = NONE;
  }
  input() {
    return this.direction === FORWARD ? this.left : this.right;
  }
  output() {
    return this.direction === FORWARD ? this.right : this.left;
  }
  markInputs(mark) {
    this.input().mark = mark;
  }
  inputsKnown(mark) {
    const v = this.input();
    return v.mark === mark || v.stay || v.determinedBy === null;
  }
  recalculate() {
    const source = this.input(), out = this.output();
    out.walk = Math.max(this.strength, source.walk);
    out.stay = source.stay;
    if (out.stay) this.execute();
  }
}

class Equal extends Binary {
  constructor(planner, left, right, strength) {
    super(left, right, strength);
    this.attach(planner);
  }
  execute() {
    this.output().value = this.input().value;
  }
}

class Scale extends Binary {
  constructor(planner, source, scale, offset, target, strength) {
    super(source, target, strength);
    this.scale = scale;
    this.offset = offset;
    this.attach(planner);
  }
  connect() {
    super.connect();
    this.scale.add(this);
    this.offset.add(this);
  }
  disconnect() {
    super.disconnect();
    this.scale.remove(this);
    this.offset.remove(this);
  }
  markInputs(mark) {
    super.markInputs(mark);
    this.scale.mark = this.offset.mark = mark;
  }
  execute() {
    if (this.direction === FORWARD) this.right.value = this.left.value * this.scale.value + this.offset.value;
    else this.left.value = ((this.right.value - this.offset.value) / this.scale.value) | 0;
  }
  recalculate() {
    const source = this.input(), out = this.output();
    out.walk = Math.max(this.strength, source.walk);
    out.stay = source.stay && this.scale.stay && this.offset.stay;
    if (out.stay) this.execute();
  }
}

class Planner {
  constructor() {
    this.mark = 0;
  }
  addIncremental(c) {
    const mark = ++this.mark;
    let overridden = c.satisfy(mark, this);
    while (overridden !== null) overridden = overridden.satisfy(mark, this);
  }
  removeIncremental(c) {
    const out = c.output();
    c.unsatisfy();
    c.disconnect();
    const unsatisfied = this.retract(out);
    for (let strength = REQUIRED; strength <= WEAKEST; strength++) {
      for (const u of unsatisfied) if (u.strength === strength) this.addIncremental(u);
    }
  }
  plan(sources) {
    const mark = ++this.mark;
    const plan = [];
    const todo = sources;
    while (todo.length > 0) {
      const c = todo.pop();
      if (c.output().mark !== mark && c.inputsKnown(mark)) {
        plan.push(c);
        c.output().mark = mark;
        this.consumers(c.output(), todo);
      }
    }
    return plan;
  }
  planFrom(constraints) {
    return this.plan(constraints.filter((c) => c.isInput() && c.satisfied()));
  }
  propagate(c, mark) {
    const todo = [c];
    while (todo.length > 0) {
      const d = todo.pop();
      if (d.output().mark === mark) {
        this.removeIncremental(c);
        return false;
      }
      d.recalculate();
      this.consumers(d.output(), todo);
    }
    return true;
  }
  retract(out) {
    out.determinedBy = null;
    out.walk = WEAKEST;
    out.stay = true;
    const unsatisfied = [];
    const todo = [out];
    while (todo.length > 0) {
      const v = todo.pop();
      for (const c of v.constraints) if (!c.satisfied()) unsatisfied.push(c);
      const determining = v.determinedBy;
      for (const next of v.constraints) {
        if (next !== determining && next.satisfied()) {
          next.recalculate();
          todo.push(next.output());
        }
      }
    }
    return unsatisfied;
  }
  consumers(v, into) {
    const determining = v.determinedBy;
    const list = v.constraints;
    for (let i = 0; i < list.length; i++) {
      const c = list[i];
      if (c !== determining && c.satisfied()) into.push(c);
    }
  }
}

function execute(plan) {
  for (let i = 0; i < plan.length; i++) plan[i].execute();
}

function change(planner, v, value) {
  const edit = new Edit(planner, v, 2);
  const plan = planner.planFrom([edit]);
  for (let i = 0; i < 10; i++) {
    v.value = value;
    execute(plan);
  }
  planner.removeIncremental(edit);
}

function chain(n) {
  const planner = new Planner();
  let previous = null, first = null, last = null;
  for (let i = 0; i <= n; i++) {
    const v = new Variable("v" + i, 0);
    if (previous !== null) new Equal(planner, previous, v, REQUIRED);
    if (i === 0) first = v;
    if (i === n) last = v;
    previous = v;
  }
  new Stay(planner, last, STRONG_DEFAULT);
  const edit = new Edit(planner, first, 2);
  const plan = planner.planFrom([edit]);
  let sum = 0;
  for (let i = 0; i < 100; i++) {
    first.value = i;
    execute(plan);
    if (last.value !== i) throw new Error("chain failed");
    sum += last.value;
  }
  return sum;
}

function projection(n) {
  const planner = new Planner();
  const scale = new Variable("scale", 10);
  const offset = new Variable("offset", 1000);
  const targets = [];
  let source = null, target = null;
  for (let i = 0; i < n; i++) {
    source = new Variable("s" + i, i);
    target = new Variable("t" + i, i);
    targets.push(target);
    new Stay(planner, source, NORMAL);
    new Scale(planner, source, scale, offset, target, REQUIRED);
  }
  change(planner, source, 17);
  if (target.value !== 1170) throw new Error("projection 1");
  change(planner, target, 1050);
  if (source.value !== 5) throw new Error("projection 2");
  change(planner, scale, 5);
  for (let i = 0; i < n - 1; i++) if (targets[i].value !== i * 5 + 1000) throw new Error("projection 3");
  change(planner, offset, 2000);
  let sum = 0;
  for (let i = 0; i < n - 1; i++) {
    if (targets[i].value !== i * 5 + 2000) throw new Error("projection 4");
    sum += targets[i].value;
  }
  return sum;
}

function main() {
  let sum = 0;
  for (let i = 0; i < 22; i++) sum += chain(400) + projection(400);
  return sum;
}

const expected = 26399010;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
