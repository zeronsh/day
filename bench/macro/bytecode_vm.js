const PUSH = 0, LOAD = 1, STORE = 2, ADD = 3, SUB = 4, MUL = 5, LESS = 6, JUMP = 7, JUMP_ZERO = 8, CALL = 9, RETURN = 10, HALT = 11, MOD = 12, DUP = 13, POP = 14;

class Assembler {
  constructor() {
    this.code = [];
    this.labels = new Map();
    this.fixups = [];
  }
  emit(...words) {
    this.code.push(...words);
    return this;
  }
  label(name) {
    this.labels.set(name, this.code.length);
    return this;
  }
  branch(op, name) {
    this.fixups.push([this.code.length + 1, name]);
    return this.emit(op, 0);
  }
  finish() {
    for (const [at, name] of this.fixups) this.code[at] = this.labels.get(name);
    return this.code;
  }
}

class Machine {
  constructor(code) {
    this.code = code;
    this.stack = new Array(256).fill(0);
    this.locals = new Array(16).fill(0);
    this.frames = [];
    this.executed = 0;
  }
  run() {
    const { code, stack, locals, frames } = this;
    let pc = 0, sp = 0, executed = 0;
    for (;;) {
      executed++;
      switch (code[pc++]) {
        case PUSH: stack[sp++] = code[pc++]; break;
        case LOAD: stack[sp++] = locals[code[pc++]]; break;
        case STORE: locals[code[pc++]] = stack[--sp]; break;
        case ADD: sp--; stack[sp - 1] = (stack[sp - 1] + stack[sp]) | 0; break;
        case SUB: sp--; stack[sp - 1] = (stack[sp - 1] - stack[sp]) | 0; break;
        case MUL: sp--; stack[sp - 1] = Math.imul(stack[sp - 1], stack[sp]); break;
        case MOD: sp--; stack[sp - 1] = stack[sp - 1] % stack[sp]; break;
        case LESS: sp--; stack[sp - 1] = stack[sp - 1] < stack[sp] ? 1 : 0; break;
        case DUP: stack[sp] = stack[sp - 1]; sp++; break;
        case POP: sp--; break;
        case JUMP: pc = code[pc]; break;
        case JUMP_ZERO: pc = stack[--sp] === 0 ? code[pc] : pc + 1; break;
        case CALL: frames.push(pc + 1); pc = code[pc]; break;
        case RETURN: pc = frames.pop(); break;
        case HALT: this.executed = executed; return stack[sp - 1];
        default: throw new Error("bad opcode");
      }
    }
  }
}

function program(limit) {
  return new Assembler()
    .emit(PUSH, 0, STORE, 0, PUSH, 0, STORE, 1)
    .label("loop")
    .emit(LOAD, 0, PUSH, limit, LESS)
    .branch(JUMP_ZERO, "end")
    .branch(CALL, "step")
    .emit(LOAD, 0, PUSH, 1, ADD, STORE, 0)
    .branch(JUMP, "loop")
    .label("step")
    .emit(LOAD, 0, DUP, MUL, PUSH, 7, MOD, LOAD, 1, ADD, DUP, POP, STORE, 1, RETURN)
    .label("end")
    .emit(LOAD, 1, HALT)
    .finish();
}

function main() {
  const machine = new Machine(program(120000));
  return machine.run() + ":" + machine.executed;
}

const expected = "79390:2520010";
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
