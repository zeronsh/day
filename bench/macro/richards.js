const IDLE = 0, WORKER = 1, HANDLER_A = 2, HANDLER_B = 3, DEVICE_A = 4, DEVICE_B = 5;
const KIND_DEVICE = 0, KIND_WORK = 1;
const PACKET_SIZE = 4;

class Packet {
  constructor(next, owner, kind) {
    this.next = next;
    this.owner = owner;
    this.kind = kind;
    this.cursor = 0;
    this.data = [0, 0, 0, 0];
  }
  appendTo(queue) {
    this.next = null;
    if (queue === null) return this;
    let last = queue;
    while (last.next !== null) last = last.next;
    last.next = this;
    return queue;
  }
}

class Task {
  constructor(scheduler, next, id, priority, queue, behavior) {
    this.next = next;
    this.id = id;
    this.priority = priority;
    this.queue = queue;
    this.behavior = behavior;
    this.runnable = queue !== null;
    this.suspended = true;
    this.held = false;
    scheduler.tasks[id] = this;
  }
  blocked() {
    return this.held || (this.suspended && !this.runnable);
  }
  run() {
    let packet = null;
    if (this.suspended && this.runnable) {
      packet = this.queue;
      this.queue = packet.next;
      this.suspended = false;
      this.runnable = this.queue !== null;
    }
    return this.behavior.run(packet);
  }
  receive(from, packet) {
    if (this.queue === null) {
      this.queue = packet;
      this.runnable = true;
      if (this.priority > from.priority) return this;
    } else {
      this.queue = packet.appendTo(this.queue);
    }
    return from;
  }
}

class Scheduler {
  constructor() {
    this.queued = 0;
    this.holds = 0;
    this.tasks = [null, null, null, null, null, null];
    this.list = null;
    this.current = null;
    this.currentId = -1;
  }
  add(id, priority, queue, behavior) {
    this.list = new Task(this, this.list, id, priority, queue, behavior);
    return this.list;
  }
  run() {
    this.current = this.list;
    while (this.current !== null) {
      if (this.current.blocked()) {
        this.current = this.current.next;
      } else {
        this.currentId = this.current.id;
        this.current = this.current.run();
      }
    }
  }
  release(id) {
    const task = this.tasks[id];
    task.held = false;
    return task.priority > this.current.priority ? task : this.current;
  }
  hold() {
    this.holds++;
    this.current.held = true;
    return this.current.next;
  }
  suspend() {
    this.current.suspended = true;
    return this.current;
  }
  send(packet) {
    const target = this.tasks[packet.owner];
    this.queued++;
    packet.next = null;
    packet.owner = this.currentId;
    return target.receive(this.current, packet);
  }
}

class Idle {
  constructor(scheduler, seed, count) {
    this.scheduler = scheduler;
    this.seed = seed;
    this.count = count;
  }
  run() {
    this.count--;
    if (this.count === 0) return this.scheduler.hold();
    if ((this.seed & 1) === 0) {
      this.seed >>= 1;
      return this.scheduler.release(DEVICE_A);
    }
    this.seed = (this.seed >> 1) ^ 0xd008;
    return this.scheduler.release(DEVICE_B);
  }
}

class Device {
  constructor(scheduler) {
    this.scheduler = scheduler;
    this.pending = null;
  }
  run(packet) {
    if (packet !== null) {
      this.pending = packet;
      return this.scheduler.hold();
    }
    if (this.pending === null) return this.scheduler.suspend();
    const ready = this.pending;
    this.pending = null;
    return this.scheduler.send(ready);
  }
}

class Worker {
  constructor(scheduler) {
    this.scheduler = scheduler;
    this.target = HANDLER_A;
    this.letter = 0;
  }
  run(packet) {
    if (packet === null) return this.scheduler.suspend();
    this.target = this.target === HANDLER_A ? HANDLER_B : HANDLER_A;
    packet.owner = this.target;
    packet.cursor = 0;
    for (let i = 0; i < PACKET_SIZE; i++) {
      this.letter = this.letter >= 26 ? 1 : this.letter + 1;
      packet.data[i] = this.letter;
    }
    return this.scheduler.send(packet);
  }
}

class Handler {
  constructor(scheduler) {
    this.scheduler = scheduler;
    this.work = null;
    this.devices = null;
  }
  run(packet) {
    if (packet !== null) {
      if (packet.kind === KIND_WORK) this.work = packet.appendTo(this.work);
      else this.devices = packet.appendTo(this.devices);
    }
    if (this.work !== null) {
      const work = this.work;
      if (work.cursor < PACKET_SIZE) {
        if (this.devices !== null) {
          const device = this.devices;
          this.devices = device.next;
          device.cursor = work.data[work.cursor];
          work.cursor++;
          return this.scheduler.send(device);
        }
      } else {
        this.work = work.next;
        return this.scheduler.send(work);
      }
    }
    return this.scheduler.suspend();
  }
}

function chain(owner, kind, count) {
  let queue = null;
  for (let i = 0; i < count; i++) queue = new Packet(queue, owner, kind);
  return queue;
}

function simulate() {
  const s = new Scheduler();
  s.add(IDLE, 0, null, new Idle(s, 1, 10000)).suspended = false;
  s.add(WORKER, 1000, chain(WORKER, KIND_WORK, 2), new Worker(s));
  s.add(HANDLER_A, 2000, chain(DEVICE_A, KIND_DEVICE, 3), new Handler(s));
  s.add(HANDLER_B, 3000, chain(DEVICE_B, KIND_DEVICE, 3), new Handler(s));
  s.add(DEVICE_A, 4000, null, new Device(s));
  s.add(DEVICE_B, 5000, null, new Device(s));
  s.run();
  return s.queued * 100000 + s.holds;
}

function main() {
  let result = 0;
  for (let i = 0; i < 10; i++) result = simulate();
  return result;
}

const expected = 2324609297;
const clock = typeof performance === "undefined" ? Date : performance;
const start = clock.now();
const actual = main();
const elapsed = clock.now() - start;
if (actual !== expected) throw new Error("expected " + expected + ", got " + actual);
(typeof print === "undefined" ? console.log : print)("ms " + elapsed);
