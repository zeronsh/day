#!/usr/bin/env python3
import bisect, collections, os, pickle, re, struct, sys, time

USAGE = """usage: tests/same-code.py BEFORE AFTER [--plant COUNT] [NAME...]
Shows for every function of two arm64 objects of one program, for macOS or Linux, that both do the same:
the same writes to memory in the same order, the same calls with the same arguments, the same results and
the same traps, whatever the registers, the memory and the flags hold at the start. It reads the machine
code by itself and shares nothing with the tools that made the second object from the first. Whatever it
cannot decide is printed and counts as a failure. With --plant every kind of mistake in
tests/planted_mistakes.py is then made COUNT times in the second object, and each has to be found.
Taken as given: functions of the system keep to the rules of their platform and read as many registers as they
have parameters; the runtime of the compiler, which has to stay the same word for word, reads one parameter; a
function whose address only ever goes to one field of the state of the engine is only called from that field,
which is only written by instructions that name it, and a state in a stack frame is handed on in x0 or x23,
which holds the state only in the handlers of instructions and in what they jump to; a slot of the stack at or
below which no address is taken is only written by the instructions that name it; a function called through a
table does not read the address of the table in the register the call left it in; a function that starts
handlers and that none of them jumps to finds them in a table its callers name; a register that a function
puts by at its start is not one of its parameters, and results are never in registers that calls keep; where a
register that calls keep is read after a call through a pointer, the function called has kept it, and where
the carry is read there, the function called has set it; where the first object reads the results of a call
and not its carry, the call does not fail; a place in the data of a Linux object that is named starts a
variable of its own; a variable of zeroes that is only named to read it stays zero; no frame lies on a stack
that is about to be entered, and what is called there through a pointer of unknown origin is a function that
keeps to the rules of the platform; the instructions of a script and its registers never share memory; what
starts a thread or changes to another stack hands over x0, x1 and the registers that calls keep; a place to
return to that a function leaves on its stack above its x29 when it changes to another one is gone back to in
the way it enters that one itself, with the registers it reads there read from the same distances."""

M64, M32 = (1 << 64) - 1, (1 << 32) - 1
SP, LO, HI, NF, ZF, CF, VF, MEM, SLOTS, SIZE = 31, 32, 64, 96, 97, 98, 99, 100, 101, 102
ARGUMENTS = frozenset((*range(0, 16), *range(19, 29), *range(LO, NF)))
KEPT = frozenset((*range(19, 29), *range(LO + 8, LO + 16)))
PASSED = frozenset((*range(0, 16), *range(18, 29), *range(LO, NF)))
OTHER, STATE, FAR = 1 << 70, 23, 1024
AWAY = -4
STUB = 0x90000010, 0xF9400210, 0xD61F0200


class Open(Exception): pass


class Loose(Exception): pass


class Asks(Exception): pass


def signed(value, bits): return value - (1 << bits) if value >> (bits - 1) & 1 else value


class Values:
    def __init__(self):
        self.nodes, self.ids, self.loose = [], {}, set()
        self.zero, self.one = self.const(0), self.const(1)
        self.stack = self.make(("base", "stack"))
        self.stacks, self.code, self.frame = {}, None, None

    def make(self, node):
        found = self.ids.get(node)
        if found is None:
            if self.loose and not (self.loose.isdisjoint(node) and (node[0] != "+" or self.loose.isdisjoint(t for t, _ in node[2]))) and node[0] != "perhaps": raise Loose
            found = self.ids[node] = len(self.nodes)
            self.nodes.append(node)
        return found

    def const(self, value): return self.make(("c", value & M64))

    def number(self, a):
        node = self.nodes[a]
        return node[1] if node[0] == "c" else None

    def linear(self, a):
        node = self.nodes[a]
        if node[0] == "c": return node[1], ()
        if node[0] == "+": return node[1], node[2]
        return 0, ((a, 1),)

    def sum(self, constant, terms, mask=M64):
        terms = tuple(sorted((a, k & mask) for a, k in terms.items() if k & mask))
        constant &= mask
        if not terms: return self.make(("c", constant))
        if not constant and len(terms) == 1 and terms[0][1] == 1: return terms[0][0]
        return self.make(("+", constant, terms))

    def add(self, a, b, times=1):
        (c, x), (d, y) = self.linear(a), self.linear(b)
        if not y: return self.plus(a, d * times)
        terms = dict(x)
        for t, k in y: terms[t] = terms.get(t, 0) + k * times
        return self.sum(c + d * times, terms)

    def plus(self, a, constant):
        if not constant & M64: return a
        c, x = self.linear(a)
        return self.make(("+", c + constant & M64, x)) if x and (c + constant & M64 or len(x) > 1 or x[0][1] != 1) else self.sum(c + constant, dict(x))

    def times(self, a, k):
        c, x = self.linear(a)
        return self.sum(c * k, {t: n * k for t, n in x})

    def is_short(self, a):
        node = self.nodes[a]
        kind = node[0]
        if kind == "c": return node[1] <= M32
        if kind in ("z", "W", "b"): return True
        if kind == "ld": return node[2] < 8
        return kind == "k" and node[2] & 1 == 1

    def short(self, a):
        if self.is_short(a): return a
        c, x = self.linear(a)
        terms = collections.defaultdict(int)
        for t, k in x:
            node = self.nodes[t]
            if node[0] == "z" or node[0] == "ld" and node[2] == 8:
                d, y = self.linear(node[1] if node[0] == "z" else self.loaded(node[1], 4, node[3]))
                c += d * k
                for u, n in y: terms[u] += n * k
            else: terms[t] += k
        inner = self.sum(c, terms, M32)
        return inner if self.is_short(inner) else self.make(("z", inner))

    def loaded(self, memory, size, address):
        for _ in range(32):
            node = self.nodes[memory]
            if node[0] != "st": break
            if node[3] == address and node[2] >= size: return self.low(node[4], size)
            if not self.apart(address, size, node[3], node[2]): break
            memory = node[1]
        return self.make(("ld", memory, size, address))

    def low(self, a, size):
        if size == 8: return a
        if size == 4: return self.short(a)
        value = self.number(a)
        if value is not None: return self.const(value & (1 << 8 * size) - 1)
        node = self.nodes[a]
        if node[0] == "ld" and node[2] <= size or node[0] == "b": return a
        return self.make(("W", "low", size, self.short(a)))

    def extended(self, a, bits, wide):
        value = self.number(a)
        if value is not None: made = self.const(signed(value & (1 << bits) - 1, bits))
        else: made = self.make(("sx", bits, self.low(a, bits // 8)))
        return made if wide else self.short(made)

    def opposite(self, e):
        node = self.nodes[e]
        if node[0] == "c": return self.const(1 - node[1])
        return node[1] if node[0] == "!" else self.make(("!", e))

    def flag(self, e): return e if self.nodes[e][0] == "c" else self.make(("b", e))

    def is_zero(self, a):
        node = self.nodes[a]
        if node[0] == "c": return self.const(node[1] == 0)
        return self.opposite(node[1]) if node[0] == "b" else self.make(("ez", a))

    def both(self, a, b):
        x, y = self.number(a), self.number(b)
        if x == 0 or y == 0: return self.zero
        if x == 1: return b
        return a if y == 1 else self.make(("both", *sorted((a, b))))

    def alike(self, a, b):
        if a == b: return self.one
        x, y = self.number(a), self.number(b)
        if x is not None and y is not None: return self.const(x == y)
        if x is not None: a, b, x = b, a, x
        elif y is not None: x = y
        if x is not None: return a if x else self.opposite(a)
        return self.make(("alike", *sorted((a, b))))

    def choice(self, e, a, b):
        node = self.nodes[e]
        if node[0] == "c": return a if node[1] else b
        if a == b: return a
        if node[0] == "!": e, a, b = node[1], b, a
        if (a, b) == (self.one, self.zero): return self.flag(e)
        if (a, b) == (self.zero, self.one): return self.flag(self.opposite(e))
        return self.make(("W" if self.is_short(a) and self.is_short(b) else "X", "if", e, a, b))

    def masked(self, a, mask):
        node = self.nodes[a]
        if node[0] == "c": return self.const(node[1] & mask)
        if mask == M64: return a
        if mask == M32: return self.short(a)
        if mask == 0: return self.zero
        if node[0] == "b" and mask & 1: return a
        if node[0] == "ld" and node[2] < 8 and mask & (1 << 8 * node[2]) - 1 == (1 << 8 * node[2]) - 1: return a
        return self.make(("W" if mask <= M32 else "X", "&", a, mask))

    def limit(self, a):
        node = self.nodes[a]
        if node[0] == "c": return node[1] + 1
        if node[0] == "k": return node[2] >> 2 or None
        if node[0] == "ld" and node[2] < 4: return 1 << 8 * node[2]
        if node[0] == "W" and node[1] == "&": return node[3] + 1
        if node[0] == "b": return 2
        return None

    def offset(self, a):
        node = self.nodes[a]
        if a == self.stack: return 0
        if a in self.stacks: return self.stacks[a]
        if node[0] == "+" and node[2] == ((self.stack, 1),): return signed(node[1], 64)
        if node[0] == "+" and len(node[2]) == 1 and node[2][0][1] == 1 and node[2][0][0] in self.stacks: return signed(node[1], 64) + self.stacks[node[2][0][0]]
        return None

    def owner(self, terms):
        found = [t for t, k in terms if t in (self.code, self.frame)]
        return found[0] if len(found) == 1 and (found[0], 1) in terms else None

    def apart(self, a, size, b, more):
        (c, x), (d, y) = self.linear(a), self.linear(b)
        if x != y: return self.code is not None and {self.owner(x), self.owner(y)} == {self.code, self.frame}
        far = d - c & M64
        return far >= size and M64 + 1 - far >= more


def bit_masks(n, immr, imms, width):
    length = (n << 6 | ~imms & 0x3F).bit_length() - 1
    size = 1 << length
    ones, turn = (imms & size - 1) + 1, immr & size - 1
    element = (1 << ones) - 1
    element = (element >> turn | element << size - turn) & (1 << size) - 1
    out = 0
    for i in range(0, width, size): out |= element << i
    return out


def arithmetic(v, s, wide, a, b, minus, sets):
    made = v.add(a, b, -1 if minus else 1)
    if not wide: made = v.short(made)
    if sets:
        x, y, bits = v.number(a), v.number(b), 64 if wide else 32
        if x is not None and y is not None:
            z, top = v.number(made), bits - 1
            carry = x >= y if minus else x + y >> bits
            over = ((x ^ y) & (x ^ z) if minus else ~(x ^ y) & (x ^ z)) >> top & 1
            s[NF], s[ZF], s[CF], s[VF] = v.const(z >> top & 1), v.const(z == 0), v.const(bool(carry)), v.const(over)
        else:
            order = (a, b) if minus else tuple(sorted((a, b)))
            s[NF], s[VF] = v.make(("n", bits, minus, *order)), v.make(("v", bits, minus, *order))
            s[ZF] = v.is_zero(made)
            left, right = v.nodes[a], v.nodes[b]
            if minus: s[CF] = v.one if y == 0 or a == b else left[1] if y == 1 and left[0] == "b" else v.opposite(right[1]) if x == 0 and right[0] == "b" else v.make(("ge", bits, a, b))
            else: s[CF] = v.zero if x == 0 or y == 0 else v.make(("carry", bits, *order))
    return made


def condition(v, s, code):
    how = code >> 1
    if how == 0: e = s[ZF]
    elif how == 1: e = s[CF]
    elif how == 2: e = s[NF]
    elif how == 3: e = s[VF]
    elif how == 4: e = v.both(s[CF], v.opposite(s[ZF]))
    elif how == 5: e = v.alike(s[NF], s[VF])
    elif how == 6: e = v.both(v.opposite(s[ZF]), v.alike(s[NF], s[VF]))
    else: return v.one
    return v.opposite(e) if code & 1 else e


def shifted(v, a, how, by, wide):
    if not by: return a
    if how == 0:
        made = v.times(a, 1 << by)
        return made if wide else v.short(made)
    return v.make(("X" if wide else "W", "shift", how, by, wide, a))


class Side:
    def __init__(self, image, mark):
        self.image, self.mark, self.done, self.other = image, mark, {}, None

    def at(self, pc):
        found = self.done.get(pc)
        if found is None: found = self.done[pc] = self.read(pc)
        return found

    def point(self, v, a):
        node = v.nodes[a]
        if node[0] != "+" or node[2] != ((self.text, 1),): return a
        at = signed(node[1], 64)
        if not 0 <= at < len(self.image.code): return a
        first = self.image.whose(at)
        return v.make(("base", "inside", self.image.starts[first], at - first)) if self.image.starts[first] in self.image.steady else a

    def leave_place(self, v, value):
        node = v.nodes[value]
        if node[0] != "+" or node[2] != ((self.text, 1),) or not 0 <= node[1] < len(self.image.code): return value
        first = self.image.whose(node[1])
        number = self.image.starts[first]
        own, others = self.image.taken_places(number), self.other.image.taken_places(number)
        if node[1] not in own or len(own) != len(others): return value
        value = v.make(("base", "moved", number, own.index(node[1])))
        self.left.add(value)
        return value

    def distance(self, v, address, size):
        node = v.nodes[address]
        if node[0] != "+" or node[2] != ((self.text, 1),) or node[1] not in self.image.distances: return None
        length, goal, minus, plus = self.image.distances[node[1]]
        if size > 1 << length or size < 4 or type(goal[0]) is str or minus[0] != self.image.text: return None
        goal = v.add(v.make(("base", "page", 3, goal, plus)), v.make(("base", "place", 4, goal, plus)))
        return v.add(goal, v.plus(self.text, minus[1]), -1)

    def load(self, v, s, address, size):
        off = v.offset(address)
        if off is not None:
            slots = s[SLOTS]
            if off in slots and size == 8: return slots[off]
            if any(o < off + size and off < o + 8 for o in slots): return v.make(("torn", self.mark, address, size))
            if 0 <= off < OTHER >> 1: self.asks = True
        else:
            node = v.nodes[address]
            if node[0] == "+" and node[2] == ((self.text, 1),):
                if any(i in self.image.distances and i + (1 << self.image.distances[i][0]) > node[1] for i in range(node[1] - 7, node[1] + size)): raise Open("a distance read in a way that is not understood")
                value = self.image.constant(node[1], size)
                if value is not None: return v.const(value)
            if node[0] == "+" and not node[1] and len(node[2]) == 2 and size == 8 and all(v.nodes[t][:2] in (("base", "page"), ("base", "place")) and v.nodes[t][3] in self.image.zeroes for t, _ in node[2]): return v.zero
        return v.loaded(s[MEM], size, address)

    def store(self, v, s, address, size, value):
        value = self.point(v, value)
        if size == 8: value = self.leave_place(v, value)
        off = v.offset(address)
        if off is not None:
            slots = s[SLOTS]
            if any(o < off + size and off < o + 8 for o in slots): slots = {o: x for o, x in slots.items() if not (o < off + size and off < o + 8)}
            if size == 8 and off < 0 and value in self.saved or size == 8 and off > OTHER >> 1 and (value in self.saved or value == v.stack):
                s[SLOTS] = {**slots, off: value}
                if value != v.stack: return
            else: s[SLOTS] = slots
            self.fills = True
        elif v.offset(value) is not None: self.shows = True
        s[MEM] = self.written(v, s[MEM], address, size, v.low(value, size), off)

    def written(self, v, memory, address, size, value, off):
        node = v.nodes[memory]
        if off is not None and node[0] == "st":
            other = v.offset(node[3])
            if other is not None and other > off and v.apart(address, size, node[3], node[2]):
                return v.make(("st", self.written(v, node[1], address, size, value, off), *node[2:]))
        return v.make(("st", memory, size, address, value))

    def put(self, v, s, register, value):
        if register < 29 and v.offset(value) is not None: self.shows = True
        if register == SP and v.offset(value) is None:
            c, terms = v.linear(value)
            if len(terms) == 1 and terms[0][1] == 1:
                v.stacks[terms[0][0]] = OTHER * (2 + terms[0][0])
                node = v.nodes[s[MEM]]
                while node[0] == "st":
                    off = v.offset(node[3])
                    if off is not None and off > OTHER >> 1 and node[2] == 8 and node[4] == v.stack and off not in s[SLOTS]: s[SLOTS] = {**s[SLOTS], off: v.stack}
                    node = v.nodes[node[1]]
        s[register] = value

    def read(self, pc):
        w, tie = self.image.word(pc), self.image.ties.get(pc)
        d, n, m, a = w & 31, w >> 5 & 31, w >> 16 & 31, w >> 10 & 31
        wide, group = w >> 31, w >> 25 & 15
        if group >> 1 == 4: return self.read_immediate(pc, w, tie, d, n, wide)
        if group >> 1 == 5: return self.read_branch(pc, w, tie, d, n, wide)
        if group & 5 == 4: return self.read_memory(pc, w, tie, d, n, m, a)
        if group & 7 == 5: return self.read_register(w, d, n, m, a, wide)
        if group & 7 == 7: return self.read_vector(w, d, n, m, a, wide)
        raise Open(f"unknown instruction {w:08x}")

    def read_immediate(self, pc, w, tie, d, n, wide):
        kind = w >> 23 & 7
        if kind < 2:
            far = (w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3
            if tie:
                if not wide: raise Open("address with a relocation")
                def run(v, s): s[d] = v.make(("base", "page", *tie))
            elif wide: raise Open("page without a relocation")
            else:
                goal = pc + signed(far, 21)
                def run(v, s): s[d] = v.plus(self.text, goal)
            return run
        if kind == 2:
            by = (w >> 10 & 0xFFF) << (12 if w >> 22 & 1 else 0)
            minus, sets = w >> 30 & 1, w >> 29 & 1
            if tie:
                if minus or sets or by: raise Open("offset with a relocation")
                def run(v, s): s[d] = v.add(s[n], v.make(("base", "place", *tie)))
                return run
            if not sets and wide:
                by = -by if minus else by
                def run(v, s): self.put(v, s, d, v.plus(s[n], by))
                return run
            def run(v, s):
                made = arithmetic(v, s, wide, s[n] if wide else v.short(s[n]), v.const(by), minus, sets)
                if not sets or d != 31: s[d] = made
            return run
        if kind == 4:
            how, mask = w >> 29 & 3, bit_masks(w >> 22 & 1, w >> 16 & 63, w >> 10 & 63, 64 if wide else 32)
            def run(v, s):
                x = v.zero if n == 31 else s[n]
                if not wide: x = v.short(x)
                if how in (0, 3): made = v.masked(x, mask)
                else: made = logic(v, how, x, v.const(mask), wide)
                if how == 3: tested(v, s, made, wide)
                if how != 3 or d != 31: s[d] = made
            return run
        if kind == 5:
            how, by, value = w >> 29 & 3, (w >> 21 & 3) * 16, w >> 5 & 0xFFFF
            if tie or how == 1: raise Open(f"unknown instruction {w:08x}")
            if how == 3:
                def run(v, s):
                    old = v.number(s[d])
                    if d == 31: return
                    if old is not None: s[d] = v.const((old & ~(0xFFFF << by) | value << by) & (M64 if wide else M32))
                    else: s[d] = v.make(("X" if wide else "W", "movk", by, value, s[d] if wide else v.short(s[d])))
                return run
            made = (value << by if how == 2 else ~(value << by)) & (M64 if wide else M32)
            def run(v, s):
                if d != 31: s[d] = v.const(made)
            return run
        if kind == 6:
            how, turn, last, bits = w >> 29 & 3, w >> 16 & 63, w >> 10 & 63, 64 if wide else 32
            if how == 3 or (w >> 22 & 1) != wide: raise Open(f"unknown instruction {w:08x}")
            def run(v, s):
                x = v.zero if n == 31 else s[n]
                if not wide: x = v.short(x)
                if how == 2 and last < turn and last + 1 == turn: made = v.times(x, 1 << bits - turn)
                elif how == 2 and last < turn and last == 31: made = v.times(v.short(x), 1 << bits - turn)
                elif how == 2 and not turn: made = v.masked(x, (1 << last + 1) - 1)
                elif how == 0 and not turn and last in (7, 15, 31): made = v.extended(x, last + 1, wide)
                elif how == 1: made = v.make(("X" if wide else "W", "bfm", turn, last, wide, s[d] if wide else v.short(s[d]), x))
                else: made = v.make(("X" if wide else "W", "field", how, turn, last, wide, x))
                if d != 31: s[d] = made if wide else v.short(made)
            return run
        if kind == 7 and w >> 29 & 3 == 0 and not w >> 21 & 1: return self.plain(w & ~0x1F03FF & ~0x0, (d,), (n, w >> 16 & 31), wide)
        raise Open(f"unknown instruction {w:08x}")

    def plain(self, key, into, sources, wide):
        def run(v, s):
            made = [v.zero if r == 31 else s[r] if wide else v.short(s[r]) for r in sources]
            for i, r in enumerate(into):
                if r != 31: s[r] = v.make(("X" if wide else "W", "op", key, i, *made))
        return run

    def read_register(self, w, d, n, m, a, wide):
        get = lambda v, s, r: v.zero if r == 31 else s[r] if wide else v.short(s[r])
        if not w >> 28 & 1:
            how, by = w >> 22 & 3, w >> 10 & 63
            if not wide and by > 31 and not (w >> 24 & 1 and w >> 21 & 1): raise Open(f"unknown instruction {w:08x}")
            if not w >> 24 & 1:
                kind, invert = w >> 29 & 3, w >> 21 & 1
                def run(v, s):
                    x, y = get(v, s, n), shifted(v, get(v, s, m), how, by, wide)
                    if invert:
                        y = v.plus(v.times(y, -1), -1)
                        if not wide: y = v.short(y)
                    made = logic(v, kind, x, y, wide)
                    if kind == 3: tested(v, s, made, wide)
                    if d != 31: s[d] = made
                return run
            minus, sets = w >> 30 & 1, w >> 29 & 1
            if w >> 21 & 1:
                if how or (a & 7) > 4: raise Open(f"unknown instruction {w:08x}")
                how, by = w >> 13 & 7, a & 7
                def run(v, s):
                    x, y = s[n] if wide else v.short(s[n]), v.zero if m == 31 else s[m]
                    if how & 3 < 3: y = v.extended(y, 8 << (how & 3), True) if how & 4 else v.low(y, 1 << (how & 3))
                    if by: y = v.times(y, 1 << by)
                    if not wide: y = v.short(y)
                    made = arithmetic(v, s, wide, x, y, minus, sets)
                    if not sets or d != 31: self.put(v, s, d, made)
                return run
            if how == 3: raise Open(f"unknown instruction {w:08x}")
            def run(v, s):
                made = arithmetic(v, s, wide, get(v, s, n), shifted(v, get(v, s, m), how, by, wide), minus, sets)
                if d != 31: self.put(v, s, d, made)
            return run
        if w >> 24 & 1:
            if w >> 29 & 3: raise Open(f"unknown instruction {w:08x}")
            return self.plain(w & ~0x1F7FFF, (d,), (n, m, a), wide)
        kind = w >> 21 & 7
        if kind == 0 and not w >> 10 & 63:
            minus, sets = w >> 30 & 1, w >> 29 & 1
            def run(v, s):
                x, y, c = get(v, s, n), get(v, s, m), s[CF]
                made = v.add(v.add(x, y, -1), v.flag(v.opposite(c)), -1) if minus else v.add(v.add(x, y), v.flag(c))
                if not wide: made = v.short(made)
                if sets:
                    for i, f in enumerate((NF, CF, VF)): s[f] = v.make(("adc", i, wide, minus, x, y, c))
                    s[ZF] = v.is_zero(made)
                if d != 31: s[d] = made
            return run
        if kind == 2 and not w >> 10 & 1 and not w >> 4 & 1 and w >> 29 & 1:
            minus, code, plain, by_number = w >> 30 & 1, w >> 12 & 15, w & 15, w >> 11 & 1
            def run(v, s):
                e = condition(v, s, code)
                then = list(s)
                arithmetic(v, then, wide, get(v, s, n), v.const(m) if by_number else get(v, s, m), minus, True)
                for f, bit in ((NF, 3), (ZF, 2), (CF, 1), (VF, 0)): s[f] = pick(v, e, then[f], v.const(plain >> bit & 1))
            return run
        if kind == 4 and not w >> 29 & 1 and not w >> 11 & 1:
            invert, more, code = w >> 30 & 1, w >> 10 & 1, w >> 12 & 15
            def run(v, s):
                x, y = get(v, s, n), get(v, s, m)
                if invert: y = v.times(y, -1) if more else v.plus(v.times(y, -1), -1)
                elif more: y = v.plus(y, 1)
                if not wide: y = v.short(y)
                if d != 31: s[d] = v.choice(condition(v, s, code), x, y)
            return run
        if kind == 6 and not w >> 29 & 1:
            if w >> 30 & 1: return self.plain(w & ~0x3FF, (d,), (n,), wide)
            return self.plain(w & ~0x1F03FF, (d,), (n, m), wide)
        raise Open(f"unknown instruction {w:08x}")

    def read_memory(self, pc, w, tie, d, n, m, a):
        size, vector, load = w >> 30, w >> 26 & 1, w >> 22 & 1
        def give(v, s, r, value, more=None):
            if vector: s[LO + r], s[HI + r] = value, v.zero if more is None else more
            elif r != 31: s[r] = value
        take = lambda v, s, r: s[LO + r] if vector else v.zero if r == 31 else s[r]
        if w >> 27 & 7 == 3 and not w >> 24 & 1:
            goal = pc + 4 * signed(w >> 5 & 0x7FFFF, 19)
            if tie or size == 3 or not vector and size == 2: raise Open("literal")
            def run(v, s):
                at = v.plus(self.text, goal)
                if vector and size == 2: give(v, s, d, self.load(v, s, at, 8), self.load(v, s, v.plus(at, 8), 8))
                else: give(v, s, d, self.load(v, s, at, 4 << size))
            return run
        if w >> 27 & 7 == 5:
            how, bytes_ = w >> 23 & 3, 4 << size if vector else 4 << size // 2
            by = signed(w >> 15 & 127, 7) * bytes_
            sign = not vector and size == 1
            if tie or size == 3 or sign and not load: raise Open(f"unknown instruction {w:08x}")
            def run(v, s):
                base = s[n]
                at = base if how == 1 else v.plus(base, by)
                if how == 1 or how == 3: s[n] = v.plus(base, by)
                places = [v.plus(at, i) for i in range(0, 2 * bytes_, min(bytes_, 8))]
                if load:
                    got = [self.load(v, s, p, min(bytes_, 8)) for p in places]
                    if sign: got = [v.extended(x, 32, True) for x in got]
                    if bytes_ == 16: give(v, s, d, got[0], got[1]); give(v, s, a, got[2], got[3])
                    else: give(v, s, d, got[0]); give(v, s, a, got[1])
                else:
                    kept = [s[LO + d], s[HI + d], s[LO + a], s[HI + a]] if bytes_ == 16 else [take(v, was, d), take(v, was, a)] if (was := s) else None
                    for p, x in zip(places, kept): self.store(v, s, p, min(bytes_, 8), x)
            if how in (1, 3) and not vector and n in (d, a) and n != 31: raise Open("written base")
            return run
        if w >> 27 & 7 == 7:
            code = w >> 22 & 3
            if vector:
                bytes_, load = (16, code & 1) if code >> 1 else (1 << size, code & 1)
                if code >> 1 and size: raise Open(f"unknown instruction {w:08x}")
            else: bytes_, load = 1 << size, code != 0
            if not vector and w >> 21 & 1 and not w >> 24 & 1 and not w >> 10 & 3: return self.shared(w & ~0x1F03FF, (d,), (n, m), size == 3)
            sign = 0 if vector or code < 2 else code
            if sign and (size == 3 or size == 2 and sign == 3):
                if size == 3 and sign == 2 and w >> 24 & 1: return lambda v, s: None
                raise Open(f"unknown instruction {w:08x}")
            after, place = None, None
            if w >> 24 & 1:
                by = (w >> 10 & 0xFFF) * bytes_
                if tie:
                    if by: raise Open("offset with a relocation")
                    place = lambda v, s: v.add(s[n], v.make(("base", "place", *tie)))
                else: place = lambda v, s: v.plus(s[n], by)
            elif not w >> 21 & 1:
                by, how = signed(w >> 12 & 0x1FF, 9), w >> 10 & 3
                if how == 2: raise Open(f"unknown instruction {w:08x}")
                place = (lambda v, s: s[n]) if how == 1 else lambda v, s: v.plus(s[n], by)
                if how: after = by
                if how and not vector and n == d and n != 31: raise Open("written base")
            elif w >> 10 & 3 == 2:
                how, by = w >> 13 & 7, bytes_.bit_length() - 1 if w >> 12 & 1 else 0
                if not how & 2: raise Open(f"unknown instruction {w:08x}")
                def place(v, s):
                    y = v.zero if m == 31 else s[m]
                    if how == 2: y = v.short(y)
                    elif how == 6: y = v.extended(y, 32, True)
                    return v.add(s[n], v.times(y, 1 << by) if by else y)
            else: raise Open(f"unknown instruction {w:08x}")
            def run(v, s):
                at = place(v, s)
                x, y = (None, None) if load else (take(v, s, d), s[HI + d] if vector else None)
                if after is not None: s[n] = v.plus(s[n], after)
                if not load:
                    self.store(v, s, at, min(bytes_, 8), x)
                    if bytes_ == 16: self.store(v, s, v.plus(at, 8), 8, y)
                elif bytes_ == 16: give(v, s, d, self.load(v, s, at, 8), self.load(v, s, v.plus(at, 8), 8))
                else:
                    x = self.distance(v, at, bytes_) if sign == 2 or bytes_ == 8 else None
                    if x is not None:
                        give(v, s, d, x)
                        return
                    x = self.load(v, s, at, bytes_)
                    give(v, s, d, v.extended(x, 8 * bytes_, sign == 2) if sign else x)
            return run
        if w >> 24 & 63 == 8:
            two, swap = w >> 21 & 1, w >> 23 & 1
            if two and not swap: raise Open(f"unknown instruction {w:08x}")
            if two: return self.shared(w & ~0x1F03FF, (m,), (n, m, d), size == 3)
            if swap: return self.shared(w & ~0x1F7FFF, (d,), (n,), size == 3) if load else self.shared(w & ~0x1F7FFF, (), (n, d), size == 3)
            return self.shared(w & ~0x1F7FFF, (d,), (n,), size == 3) if load else self.shared(w & ~0x1F7FFF, (m,), (n, d), size == 3)
        raise Open(f"unknown instruction {w:08x}")

    def shared(self, key, into, sources, wide):
        def run(v, s):
            took = [self.point(v, s[r]) if i == 0 else v.zero if r == 31 else s[r] if wide else v.short(s[r]) for i, r in enumerate(sources)]
            if any(v.offset(x) is not None for x in took[1:]): self.shows = True
            s[MEM] = v.make(("sync", key, s[MEM], *took))
            for r in into:
                if r != 31: s[r] = v.make(("X" if wide else "W", "got", s[MEM]))
        return run

    def read_branch(self, pc, w, tie, d, n, wide):
        if w >> 26 & 31 == 5:
            goal = pc + 4 * signed(w & 0x3FFFFFF, 26)
            goal = self.image.aimed(tie) if tie else goal
            if wide and not tie and self.image.inner[0] < goal < self.image.inner[1] and not self.image.inner[0] <= pc < self.image.inner[1]: return self.stop(pc, goal - self.image.inner[0])
            return ("call" if wide else "jump", goal)
        if w >> 24 == 0x54 and not w >> 4 & 1:
            goal, code = pc + 4 * signed(w >> 5 & 0x7FFFF, 19), w & 15
            return "if", goal, lambda v, s: condition(v, s, code)
        if w >> 25 & 63 == 26:
            goal, no = pc + 4 * signed(w >> 5 & 0x7FFFF, 19), w >> 24 & 1
            def test(v, s):
                e = v.is_zero(v.zero if d == 31 else s[d] if wide else v.short(s[d]))
                return v.opposite(e) if no else e
            return "if", goal, test
        if w >> 25 & 63 == 27:
            goal, no, bit = pc + 4 * signed(w >> 5 & 0x3FFF, 14), w >> 24 & 1, wide << 5 | w >> 19 & 31
            def test(v, s):
                e = v.is_zero(v.masked(v.zero if d == 31 else s[d] if bit > 31 else v.short(s[d]), 1 << bit))
                return v.opposite(e) if no else e
            return "if", goal, test
        if w & 0xFFFFFC1F == 0xD61F0000: return "leap", n
        if w & 0xFFFFFC1F == 0xD63F0000: return "ask", n
        if w & 0xFFFFFC1F == 0xD65F0000: return "ret", n
        if w & 0xFFE0001F == 0xD4200000: return self.stop(pc, w >> 5 & 0xFFFF)
        if w == 0xD503201F: return lambda v, s: None
        if w == 0xD4000001 or w & 0xFFE0001F == 0xD4000001:
            def run(v, s):
                s[MEM] = v.make(("system", w, s[MEM], *(s[i] for i in ((0, 1, 2, 3, 4, 5, 8) if self.image.linux else (*range(9), 16)))))
                s[0], s[1], s[CF] = (v.make(("X", "got", s[MEM], i)) for i in range(3))
            return run
        if w & 0xFFFFF01F == 0xD503301F: return self.shared(w, (), (), True)
        if w & 0xFFF00000 == 0xD5300000: return self.shared(w & ~31, (d,), (), True)
        if w & 0xFFF80000 == 0xD5080000: return self.shared(w & ~31, (), (d,), True)
        raise Open(f"unknown instruction {w:08x}")

    def stop(self, pc, how):
        reason = self.image.reasons.get(pc)
        if reason is None and pc > self.image.inner[0] and how != 0xD004: raise Open(f"the trap at {pc:x} has no reason")
        return "trap", (how, reason)

    def read_vector(self, w, d, n, m, a, wide):
        kind = w >> 24 & 0x7F
        lanes = lambda v, s, r: (s[LO + r], s[HI + r])
        def vector(key, sources, full=True, one=False):
            def run(v, s):
                took = [x for r in sources for x in (lanes(v, s, r) if full else (s[LO + r],))]
                s[LO + d], s[HI + d] = v.make(("X", "op", key, 0, *took)), v.zero if one else v.make(("X", "op", key, 1, *took))
            return run
        def lanes_apart(key, sources, half):
            def run(v, s):
                s[LO + d], s[HI + d] = v.make(("X", "op", key, "lane", *(s[LO + r] for r in sources))), v.zero if half else v.make(("X", "op", key, "lane", *(s[HI + r] for r in sources)))
            return run
        if kind == 0x1F: return vector(w & ~0x1F7FFF, (n, m, a), False, True)
        if kind == 0x1E:
            low, scale = w >> 10 & 63, w >> 22 & 3
            if not w >> 21 & 1 or low == 0:
                code, way = w >> 16 & 7, w >> 19 & 3
                if w >> 21 & 1 and code in (6, 7):
                    if way or (scale, wide) not in ((0, 0), (1, 1)): raise Open(f"unknown instruction {w:08x}")
                    def run(v, s):
                        if code == 6:
                            if d != 31: s[d] = s[LO + n] if wide else v.short(s[LO + n])
                        else:
                            x = v.zero if n == 31 else s[n]
                            s[LO + d], s[HI + d] = x if wide else v.short(x), v.zero
                    return run
                key = w & ~0x3FF
                if code in (2, 3):
                    def run(v, s):
                        x = v.zero if n == 31 else s[n]
                        s[LO + d], s[HI + d] = v.make(("X", "op", key, 0, x if wide else v.short(x))), v.zero
                    return run
                def run(v, s):
                    if d != 31: s[d] = v.make(("X" if wide else "W", "op", key, 0, s[LO + n]))
                return run
            if wide: raise Open(f"unknown instruction {w:08x}")
            if low & 31 == 16:
                if w >> 15 & 63 == 0 and scale == 1:
                    def run(v, s): s[LO + d], s[HI + d] = s[LO + n], v.zero
                    return run
                return vector(w & ~0x3FF, (n,), False, True)
            if low & 15 == 8 or low & 3 == 1:
                key, zero, code = w & ~0x1F03E0, low & 15 == 8 and d & 8, w >> 12 & 15
                def run(v, s):
                    took = [s[LO + n], v.zero if zero else s[LO + m]]
                    if low & 3 == 1: took.append(condition(v, s, code))
                    for i, f in enumerate((NF, ZF, CF, VF)): s[f] = v.make(("fcmp", i, key, *took))
                return run
            if low & 7 == 4: return vector(w & ~31, (), False, True)
            if low & 3 == 2: return vector(w & ~0x1F03FF, (n, m), False, True)
            code = w >> 12 & 15
            def run(v, s): s[LO + d], s[HI + d] = v.make(("X", "fsel", scale, condition(v, s, code), s[LO + n], s[LO + m])), v.zero
            return run
        if wide or kind & 0x0E != 0x0E: raise Open(f"unknown instruction {w:08x}")
        whole, minus, one = w >> 30 & 1, w >> 29 & 1, kind >> 4 & 1
        half = one or not whole
        if one and not whole: raise Open(f"unknown instruction {w:08x}")
        if kind & 1:
            if not w >> 10 & 1: return vector(w & ~0x1F03FF | w & 0x100000, (n, w >> 16 & (31 if w >> 22 & 3 > 1 else 15), d), True, half)
            if not w >> 19 & 15:
                if one or w >> 11 & 1: raise Open(f"unknown instruction {w:08x}")
                code = w >> 12 & 15
                if code < 12 and code & 1: return vector(w & ~31, (d,), True, half)
                if (code == 14 or code < 12 and not minus) and not w >> 5 & 31 and not w >> 16 & 7 and not (code < 14 and minus):
                    def run(v, s): s[LO + d] = s[HI + d] = v.zero
                    return run
                return vector(w & ~31, (), True, half)
            code = w >> 11 & 31
            reads = code in (2, 6) or minus and code in (8, 10) or whole and not one and 16 <= code < 20
            if code == 20 and not one: half = False
            return (vector if 16 <= code <= 20 else lanes_apart)(*((w & ~0x3FF, (n, d) if reads else (n,)) + ((True, half) if 16 <= code <= 20 else (half,))))
        code = w >> 11 & 31
        if w >> 21 & 1:
            if w >> 10 & 1:
                if code == 16 and w >> 22 & 3 == 3:
                    sign = -1 if minus else 1
                    def run(v, s): s[LO + d], s[HI + d] = v.add(s[LO + n], s[LO + m], sign), v.zero if one else v.add(s[HI + n], s[HI + m], sign)
                    return run
                if code == 3 and not minus and w >> 22 & 3 == 2 and n == m and not one:
                    def run(v, s): s[LO + d], s[HI + d] = s[LO + n], v.zero if half else s[HI + n]
                    return run
                reads = code == 3 and minus and w >> 22 & 3 or code in (15, 18, 25, 29)
                sources = (n, m, d) if reads else (n, m)
                if code in (20, 21, 23) or minus and code in (24, 26, 30): return vector(w & ~0x1F03FF, sources, not half, half)
                return lanes_apart(w & ~0x1F03FF, sources, half)
            if w >> 11 & 1:
                part, code = w >> 17 & 15, w >> 12 & 31
                if part == 0 and code not in (18, 19, 20, 22, 23): return lanes_apart(w & ~0x3FF, (n, d) if code in (3, 6) else (n,), half)
                if part == 0 and code == 23 and not minus and not one: return vector(w & ~0x3FF, (n,))
                if part == 0: return vector(w & ~0x3FF, (n, d) if code in (3, 6) or whole and not one and code in (18, 20, 22) else (n,), True, half)
                if part == 8: return vector(w & ~0x3FF, (n,), True, True)
                raise Open(f"unknown instruction {w:08x}")
            code = w >> 12 & 15
            return vector(w & ~0x1F03FF, (n, m, d) if code in (5, 8, 9, 10, 11) or whole and code in (4, 6) else (n, m), True, one)
        if w >> 10 & 1 and not w >> 15 & 1 and not w >> 22 & 3:
            five, four = w >> 16 & 31, w >> 11 & 15
            step = five & -five
            if not step or step > 8: raise Open(f"unknown instruction {w:08x}")
            index = five >> step.bit_length()
            lane = lambda v, s: lane_of(v, s[HI + n] if index * step >= 8 else s[LO + n], index * step % 8, step)
            if minus:
                goal, source = index * step, four
                if source % step: raise Open(f"unknown instruction {w:08x}")
                def run(v, s):
                    x, r = lane_of(v, s[HI + n] if source >= 8 else s[LO + n], source % 8, step), (HI if goal >= 8 else LO) + d
                    s[r] = x if step == 8 else v.make(("X", "lay", step, goal % 8, s[r], x))
                return run
            if four in (0, 1):
                if four and one: raise Open(f"unknown instruction {w:08x}")
                def run(v, s):
                    x = lane(v, s) if not four else v.low(v.zero if n == 31 else s[n], step)
                    if step < 8 and not one: x = v.make(("X", "spread", step, x))
                    s[LO + d], s[HI + d] = x, v.zero if half else x
                return run
            if four == 3:
                if not whole: raise Open(f"unknown instruction {w:08x}")
                def run(v, s):
                    x, r, at = v.low(v.zero if n == 31 else s[n], step), (HI if index * step >= 8 else LO) + d, index * step % 8
                    s[r] = x if step == 8 else v.make(("X", "lay", step, at, s[r], x))
                return run
            if four == 7:
                def run(v, s):
                    if d != 31: s[d] = lane(v, s)
                return run
        if one: raise Open(f"unknown instruction {w:08x}")
        if not w >> 10 & 3 and not w >> 15 & 1 and not minus and not w >> 22 & 3:
            count = (w >> 13 & 3) + 1
            table = tuple((n + i) % 32 for i in range(count))
            return vector(w & ~0x1F03FF, (*table, m, d) if w >> 12 & 1 else (*table, m), True, half)
        if w >> 10 & 3 == 2 and not w >> 15 & 1 and not minus: return vector(w & ~0x1F03FF, (n, m), True, half)
        if not w >> 10 & 1 and not w >> 15 & 1 and minus and not w >> 22 & 3: return vector(w & ~0x1F03FF, (n, m), True, half)
        raise Open(f"unknown instruction {w:08x}")


def lane_of(v, half, at, size): return half if size == 8 else v.make(("W", "lane", at, size, half)) if at or size < 4 else v.short(half)


def pick(v, e, a, b):
    value = v.number(e)
    if value is not None: return a if value else b
    return a if a == b else v.make(("pick", e, a, b))


def logic(v, how, x, y, wide):
    a, b = v.number(x), v.number(y)
    if a is not None and b is not None: return v.const(a | b if how == 1 else a ^ b if how == 2 else a & b)
    if how in (0, 3):
        if a is not None or b is not None: return v.masked(y if a is not None else x, a if a is not None else b)
        if x == y: return x
    elif a == 0: return y
    elif b == 0: return x
    return v.make(("X" if wide else "W", "logic", how % 3, *sorted((x, y))))


def tested(v, s, made, wide):
    s[NF], s[ZF], s[CF], s[VF] = v.make(("top", wide, made)) if v.number(made) is None else v.const(v.number(made) >> (63 if wide else 31) & 1), v.is_zero(made), v.zero, v.zero


class Image:
    def __init__(self, path):
        self.path, self.data = path, open(path, "rb").read()
        self.ties, self.sections, self.links, self.missing, self.marks, self.entries, self.ways_back = {}, [], [], [], collections.defaultdict(set), set(), {}
        self.linux = self.data[:4] == b"\x7fELF"
        if self.data[:4] == b"\xcf\xfa\xed\xfe" and self.data[4:8] == b"\x0c\0\0\1": self.read_mach()
        elif self.data[:6] == b"\x7fELF\2\1" and self.data[18:20] == b"\xb7\0": self.read_elf()
        else: sys.exit(f"{path} is no arm64 object")
        self.words = struct.unpack(f"<{len(self.code) // 4}I", self.code[:len(self.code) & ~3])
        self.starts, self.numbers = {}, []
        for name, at in self.functions: self.numbers.append(self.starts.setdefault(at, len(self.numbers)))
        self.bounds = sorted(self.starts)
        self.names = [name for name, _ in self.functions]
        self.places, self.steady = {number: at for at, number in self.starts.items()}, set()
        self.read_reasons()

    def read_reasons(self):
        start = next(at for name, at in self.functions if name in ("l_dream.0", "dream_attach"))
        end, self.reasons, self.inner = next((x for x in self.bounds if x > start), len(self.code)), {}, (start, 0)
        self.inner = start, end
        inside = lambda i, spot: i == self.text and start <= spot < end
        read = [(goal, x) for x, (i, spot, _, goal, minus, _) in enumerate(self.links) if inside(i, spot) and minus] + [((goal[0], goal[1] - spot + start), spot) for spot, (_, goal, _) in self.ties.items() if inside(self.text, spot) and goal[0] != "outside"]
        read = sorted((goal, spot) for goal, spot in read if self.sections[goal[0]][0] in ("__TEXT,__const", ".rodata"))
        if len(read) != 2 or read[0][0][0] != read[1][0][0]: sys.exit(f"{self.path}: the runtime reads its table of traps in another way")
        ((section, at), one), ((_, stop), other) = read
        name, _, data = self.sections[section]
        self.sections[section] = name, at, data[:at]
        for spot in (one, other):
            if self.data[:1] == b"\x7f": self.ties[spot] = self.ties[spot][0], ("outside", "the table of traps"), 0
            else: self.links[spot] = *self.links[spot][:3], ("outside", "the table of traps"), *self.links[spot][4:]
        if any(goal[0] == section and goal[1] > at for goal in [x[1] for x in self.ties.values()] + [x[3] for x in self.links]) or any(x[0] == section and x[1] >= at for x in self.links): sys.exit(f"{self.path}: something reads the table of traps")
        first = at

        def number():
            nonlocal at
            value = bits = 0
            while True:
                b = data[at]
                value, at, bits = value | (b & 127) << bits, at + 1, bits + 7
                if b < 128: return value

        while True:
            place, at = int.from_bytes(data[at:at + 4], "little"), at + 4
            if place == M32: break
            while True:
                word = number()
                if not word & 15: break
                if word & 15 == 15: continue
                place += word >> 4
                number(), number()
                self.reasons[start + place] = word & 15
        if stop not in (first, at) or at > len(data): sys.exit(f"{self.path}: the table of traps ends elsewhere")

    def read_mach(self):
        d, at, symbols = self.data, 32, None
        rows = []
        for _ in range(struct.unpack_from("<I", d, 16)[0]):
            kind, size = struct.unpack_from("<II", d, at)
            if kind == 0x19:
                for i in range(struct.unpack_from("<I", d, at + 64)[0]):
                    p = at + 72 + 80 * i
                    names = tuple(d[p + n:p + n + 16].split(b"\0")[0].decode() for n in (16, 0))
                    rows.append((",".join(names), *struct.unpack_from("<QQIIIII", d, p + 32)))
            elif kind == 2: symbols = struct.unpack_from("<4I", d, at + 8)
            at += size
        table, self.functions = [], []
        text = next(i for i, row in enumerate(rows) if row[0] == "__TEXT,__text")
        for i in range(symbols[1]):
            name, kind, section, extra, value = struct.unpack_from("<IBBHQ", d, symbols[0] + 16 * i)
            end = d.index(b"\0", symbols[2] + name)
            name = d[symbols[2] + name:end].decode()
            if kind & 0xE0: table.append(None)
            elif kind & 14 == 14:
                table.append((section - 1, value - rows[section - 1][1]))
                self.marks[section - 1].add(value - rows[section - 1][1])
                if section - 1 == text and name:
                    self.functions.append((name, value - rows[text][1]))
                    if kind & 1: self.entries.add(value - rows[text][1])
            else: table.append(("outside", name)); self.missing.append(name)
        def place(address):
            for i, row in enumerate(rows):
                if row[1] <= address < row[1] + row[2]: return i, address - row[1]
            return next((i, address - row[1]) for i, row in enumerate(rows) if row[1] <= address <= row[1] + row[2])
        self.text = text
        for i, (name, address, size, offset, _, reloc, count, flags) in enumerate(rows):
            body = b"" if flags & 0xFF in (1, 12, 18) else d[offset:offset + size]
            self.sections.append((name, size, body))
            if i == text: self.code = body
            more, minus = 0, None
            for n in range(count):
                spot, info = struct.unpack_from("<iI", d, reloc + 8 * n)
                kind, length, number = info >> 28, info >> 25 & 3, info & 0xFFFFFF
                goal = table[number] if info >> 27 & 1 else None
                if kind == 10: more = signed(number, 24); continue
                if kind == 1: minus = goal; continue
                if kind == 0 and goal is None:
                    where = int.from_bytes(body[spot:spot + (1 << length)], "little")
                    goal, keep = place(where), where
                    goal, plus = (goal[0], goal[1]), 0
                else: plus = more
                if goal is None: raise SystemExit(f"{self.path}: a relocation at {name}+{spot:x} is not understood")
                if name == "__LD,__compact_unwind": continue
                if minus is not None: self.links.append((i, spot, ("apart", length), goal, minus, plus)); minus = None
                elif i == text: self.ties[spot] = (kind, goal, plus)
                else: self.links.append((i, spot, (kind, length, info >> 27 & 1), goal, None, plus))
                more = 0

    def read_elf(self):
        d = self.data
        start, = struct.unpack_from("<Q", d, 40)
        size, count, strings = struct.unpack_from("<3H", d, 58)
        heads = [struct.unpack_from("<IIQQQQIIQQ", d, start + size * i) for i in range(count)]
        text_of = lambda section, at: d[heads[section][4] + at:d.index(b"\0", heads[section][4] + at)].decode()
        names = [text_of(strings, head[0]) for head in heads]
        self.text, table, self.functions = names.index(".text"), [], []
        signs = names.index(".symtab")
        for i in range(heads[signs][5] // 24):
            name, info, _, section, value, _ = struct.unpack_from("<IBBHQQ", d, heads[signs][4] + 24 * i)
            name = text_of(heads[signs][6], name)
            if section == 0: table.append(("outside", name)); self.missing.append(name)
            else: table.append((section, value)); self.marks[section].add(value)
            if section == self.text and info & 15 == 2 and name:
                self.functions.append((name, value))
                if info >> 4: self.entries.add(value)
        for i, head in enumerate(heads):
            body = b"" if head[1] == 8 else d[head[4]:head[4] + head[5]]
            if head[1] == 4:
                for at in range(0, head[5], 24):
                    spot, info, plus = struct.unpack_from("<QQq", body, at)
                    goal, kind = table[info >> 32], info & 0xFFFFFFFF
                    if goal[0] != "outside": goal, plus = (goal[0], goal[1] + plus), 0
                    if goal[0] not in ("outside", self.text): self.marks[goal[0]].add(goal[1])
                    if head[7] == self.text: self.ties[spot] = (kind, goal, plus)
                    else: self.links.append((head[7], spot, kind, goal, None, plus))
            elif i == self.text: self.code = body
            if head[1] not in (2, 3, 4): self.sections.append((names[i], head[5], body))
            else: self.sections.append((names[i], 0, b""))

    def taken_places(self, number):
        at = self.places[number]
        n = bisect.bisect_right(self.bounds, at)
        end = self.bounds[n] if n < len(self.bounds) else 4 * len(self.words)
        goals = [pc + signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21) for pc in range(at, end, 4) for w in (self.words[pc >> 2],) if w >> 24 & 159 == 16 and pc not in self.ties]
        return [goal for goal in goals if at < goal < end]

    def common(self, goal):
        if goal is None or goal[0] != self.text: return goal
        if goal[1] not in self.starts and self.words[goal[1] >> 2:(goal[1] >> 2) + 3] == STUB and self.ties.get(goal[1], ("", ("",)))[1][0] == "outside": return self.ties[goal[1]][1]
        return ("function", self.starts[goal[1]]) if goal[1] in self.starts else ("inside", goal[1], self.path)

    def agree(self):
        self.stubs = {(i, at): goal[1] for i, at, _, goal, _, _ in self.links if goal[0] == "outside" and struct.unpack("<3I", (self.sections[i][2][at:at + 12] + bytes(12))[:12]) == STUB}
        self.stubs.update((goal, goal[1]) for goal in map(self.common, [goal for _, goal, _ in self.ties.values()]) if goal[0] == "outside")
        self.ties = {at: (kind, self.common(goal), plus) for at, (kind, goal, plus) in self.ties.items()}
        self.distances = {at: (kind[1], self.common(goal), minus, plus) for i, at, kind, goal, minus, plus in self.links if i == self.text and minus is not None}
        reads, named = set(), {self.common(x) for _, _, _, goal, minus, _ in self.links for x in (goal, minus)}
        for at, (_, goal, plus) in self.ties.items():
            w, more = self.words[at >> 2], self.words[(at >> 2) + 1]
            if plus or not (w >> 24 & 159 == 144 and more >> 22 == 0x3E5 and more >> 5 & 31 == w & 31 and self.ties.get(at + 4, ("",))[1:] == (goal, 0) or w >> 22 == 0x3E5 and self.ties.get(at - 4, ("",))[1:] == (goal, 0)): named.add(goal)
            else: reads.add(goal)
        self.zeroes = {goal for goal in reads - named if type(goal[0]) is int and not self.sections[goal[0]][2] and self.sections[goal[0]][1]}
        self.tables = collections.defaultdict(set)
        marks = {i: sorted(x) for i, x in self.marks.items()}
        for i, at, kind, goal, minus, plus in self.links:
            goal = self.common(goal)
            if goal[0] == "function" and minus is None and i in marks:
                n = bisect.bisect_right(marks[i], at)
                self.tables[i, marks[i][n - 1] if n else 0].add(goal[1])
        self.groups, ends = {}, collections.Counter()
        for i, at, kind, goal, minus, plus in self.links:
            if self.common(goal)[0] == "function" and minus is None and i in marks:
                n = bisect.bisect_right(marks[i], at)
                group = i, marks[i][n - 1] if n else 0
                ends[group] = max(ends[group], at + 8)
        for goal in {goal for _, goal, _ in self.ties.values()} | {self.common(goal) for _, _, _, goal, _, _ in self.links}:
            if goal[0] in marks:
                n = bisect.bisect_right(marks[goal[0]], goal[1])
                group = goal[0], marks[goal[0]][n - 1] if n else 0
                if group not in ends or goal[1] < ends[group]: self.groups[goal] = group
        self.shown = {self.groups[goal] for goal in (self.common(x[3]) for x in self.links) if goal in self.groups} | {group for goal, group in self.groups.items() if goal != group}
        self.links = sorted((i, (self.starts[self.whose(at)], at - self.whose(at)) if i == self.text else at, str(kind[0] if i == self.text and type(kind) is tuple else kind), str(self.common(goal)), str(self.common(minus)), plus) for i, at, kind, goal, minus, plus in self.links)
        self.named = {goal[1] for _, goal, _ in self.ties.values() if goal[0] == "function"}

    def fields(self, states, handled):
        uses, held = collections.defaultdict(set), {}
        for at, (_, goal, _) in self.ties.items():
            if goal[0] == "function": uses[goal[1]].add(at)
        known = {}
        def own(field, base, at, sure=False):
            if field >= FAR: return base != SP
            low = self.whose(at)
            if self.starts[low] not in handled: return False
            if low not in known: known[low] = self.copies(low, states)
            return base in known[low][sure].get(at, ())
        frames = collections.defaultdict(set)
        for i, w in enumerate(self.words):
            if w >> 22 in (0x244, 0x245) and w >> 5 & 31 == SP and w & 31 in (0, states): frames[self.whose(4 * i)].add((w >> 10 & 0xFFF) << (12 if w >> 22 & 1 else 0))
        for number, spots in uses.items():
            if any(number in members for members in self.tables.values()) or len(spots) % 2: continue
            fields, inside = set(), []
            for at in sorted(spots)[::2]:
                (x, y), end = self.words[at >> 2:(at >> 2) + 2], at + 8
                register = y & 31
                while end < at + 40:
                    z = self.words[end >> 2]
                    if z >> 21 == 0x4D4 and z >> 10 & 3 == 0 and register in (z >> 5 & 31, z >> 16 & 31): register = z & 31
                    elif not (z >> 24 & 159 == 144 or z >> 22 == 0x244) or z & 31 == register: break
                    end += 4
                sound = at + 4 in spots and x >> 24 & 159 == 144 and y >> 22 == 0x244 and x & 31 == y & 31 == y >> 5 & 31 and register == z & 31 and z >> 22 == 0x3E4
                field = (z >> 10 & 0xFFF) * 8
                if sound and z >> 5 & 31 == SP: inside.append((field, frames[self.whose(at)]))
                else: fields.add(field if sound and own(field, z >> 5 & 31, end, True) else None)
            if len(fields) == 1 and None not in fields and all(at - min(fields) in places for at, places in inside): held[number] = fields.pop()
        kept, lost = collections.defaultdict(set), set()
        asking = {self.whose(4 * i) for i, w in enumerate(self.words) if w & 0xFFFFFC1F == 0xD63F0000}
        wanted = set(held.values()) | {(w >> 10 & 0xFFF) * 8 for i, w in enumerate(self.words) if w >> 22 == 0x3E5 and w >> 5 & 31 != SP and (w >> 10 & 0xFFF) * 8 >= FAR and self.whose(4 * i) in asking}
        for at, w in enumerate(self.words):
            if w >> 22 not in (0x3E4, 0x2A4): continue
            places = [((w >> 10 & 0xFFF) * 8, w & 31)] if w >> 22 == 0x3E4 else [((w >> 15 & 127) * 8, w & 31), ((w >> 15 & 127) * 8 + 8, w >> 10 & 31)]
            if w >> 5 & 31 == SP: places = [(field - inner, register) for field, register in places for inner in frames[self.whose(4 * at)] if field - inner >= FAR]
            for field, register in places:
                if field in wanted and field not in lost and (w >> 5 & 31 == SP or own(field, w >> 5 & 31, 4 * at)):
                    found = self.origins(4 * at, register)
                    kept[field] |= found - {None}
                    if None in found: lost.add(field)
        held = {number: field for number, field in held.items() if field not in lost}
        for number, spots in uses.items():
            for at in spots:
                z = self.words[(at >> 2) + 2] if at + 8 < 4 * len(self.words) else 0
                if z >> 22 == 0x3E4 and (z >> 10 & 0xFFF) * 8 in wanted - lost: kept[(z >> 10 & 0xFFF) * 8].add(number)
        return held, {field: numbers - {0} for field, numbers in kept.items() if field not in lost and numbers - {0}}

    def origins(self, at, register):
        low = self.whose(at)
        if low not in self.ways_back:
            n = bisect.bisect_right(self.bounds, low)
            back = self.ways_back[low] = collections.defaultdict(list)
            for pc in range(low, self.bounds[n] if n < len(self.bounds) else 4 * len(self.words), 4):
                w = self.words[pc >> 2]
                if w >> 26 == 5: back[pc + 4 * signed(w & 0x3FFFFFF, 26)].append(pc)
                elif w >> 25 not in (0x6B,) and w >> 21 != 0x6A1: back[pc + 4].append(pc)
                if w >> 24 == 0x54 or w >> 25 & 63 == 26: back[pc + 4 * signed(w >> 5 & 0x7FFFF, 19)].append(pc)
                elif w >> 25 & 63 == 27: back[pc + 4 * signed(w >> 5 & 0x3FFF, 14)].append(pc)
        back, out, seen, work = self.ways_back[low], set(), set(), [(at, register)]
        while work:
            pc, r = work.pop()
            if (pc, r) in seen: continue
            seen.add((pc, r))
            if r == 31: out.add(0); continue
            if pc == low or not back[pc] or len(seen) > 4000: return out | {None}
            for before in back[pc]:
                w, tie = self.words[before >> 2], self.ties.get(before)
                if w >> 26 & 31 == 5 and w >> 31 or w & 0xFFFFFC1F == 0xD63F0000:
                    if r in KEPT: work.append((before, r))
                    else: return out | {None}
                elif w & 0xFFE0FFE0 == 0xAA0003E0 and w & 31 == r: work.append((before, w >> 16 & 31))
                elif w >> 21 == 0x4D4 and w >> 10 & 3 == 0 and w & 31 == r: work += [(before, w >> 5 & 31), (before, w >> 16 & 31)]
                elif w & 0x7FFFFFFF == 0x52800000 | r: out.add(0)
                elif w >> 22 == 0x244 and w & 31 == r and tie and tie[1][0] == "function" and not tie[2]: out.add(tie[1][1])
                elif r in self.changed(w): return out | {None}
                else: work.append((before, r))
        return out

    def changed(self, w):
        if w >> 26 & 31 == 5 or w >> 25 & 63 in (26, 27) or w >> 24 == 0x54: return ()
        if w >> 27 & 5 == 5 and not w >> 25 & 1:
            pair, moved = w >> 27 & 7 == 5, (w >> 5 & 31,) if (w >> 23 & 1 if w >> 27 & 7 == 5 else w >> 24 & 1 == 0 and w >> 21 & 1 == 0 and w >> 10 & 1) else ()
            if w >> 26 & 1: return moved
            if pair: return (w & 31, w >> 10 & 31, *moved) if w >> 22 & 1 else moved
            return (w & 31, *moved) if w >> 22 & 3 or w >> 24 & 1 == 0 and w >> 21 & 1 and w >> 10 & 3 == 0 else moved
        if w >> 24 & 63 == 8: return w & 31, w >> 10 & 31, w >> 16 & 31
        return w & 31,

    def copies(self, low, first):
        n, out = bisect.bisect_right(self.bounds, low), []
        high = self.bounds[n] if n < len(self.bounds) else 4 * len(self.words)
        for sure in (False, True):
            held, work = {low: frozenset({first})}, [low]
            while work:
                pc = work.pop()
                w, now, goals = self.words[pc >> 2], set(held[pc]), [pc + 4]
                if w >> 26 == 5: goals = [pc + 4 * signed(w & 0x3FFFFFF, 26)]
                elif w >> 24 == 0x54 or w >> 25 & 63 == 26: goals.append(pc + 4 * signed(w >> 5 & 0x7FFFF, 19))
                elif w >> 25 & 63 == 27: goals.append(pc + 4 * signed(w >> 5 & 0x3FFF, 14))
                elif w >> 26 == 37 or w & 0xFFFFFC1F == 0xD63F0000: now -= {*range(19), 30}
                elif w >> 25 == 0x6B or w >> 21 == 0x6A1: goals = []
                elif w >> 27 & 5 == 5 and not w >> 25 & 1:
                    pair, load, base = w >> 27 & 7 == 5, w >> 22 & 1, w >> 5 & 31
                    names = (w & 31, w >> 10 & 31) if pair else (w & 31,)
                    place = signed(w >> 15 & 127, 7) * 8 if pair else (w >> 10 & 0xFFF) * 8
                    plain = not w >> 26 & 1 and (w >> 22 in (0x3E4, 0x3E5) or w >> 23 == 0x152)
                    slots = [("slot", place + 8 * i) for i in range(len(names))]
                    if w >> 26 & 1: pass
                    elif plain and base == SP:
                        was = set(now)
                        for name, slot in zip(names, slots):
                            now.discard(name if load else slot)
                            if (slot if load else name) in was: now.add(name if load else slot)
                    elif load or sure and not pair and w >> 24 & 1 == 0 and w >> 21 & 1 and w >> 10 & 3 == 0: now -= {*names}
                    if sure and base == SP and not load and not plain: now = {x for x in now if type(x) is int}
                    if (w >> 23 & 1 if pair else w >> 24 & 1 == 0 and w >> 21 & 1 == 0 and w >> 10 & 1): now -= {base}
                elif w & 0xFFE0FFE0 == 0xAA0003E0:
                    copied = w >> 16 & 31 in now
                    now.discard(w & 31)
                    if copied: now.add(w & 31)
                else:
                    if sure and w >> 24 & 63 == 8: now.discard(w >> 16 & 31)
                    if w & 31 == SP and w >> 24 in (0x91, 0xD1, 0x8B, 0xCB): now = {x for x in now if type(x) is int} if sure else now
                    if w & 31 in now and (sure or w >> 26 & 7 in (4, 2) or w >> 25 & 7 == 5): now.discard(w & 31)
                for goal in goals:
                    if not low <= goal < high: continue
                    was = held.get(goal)
                    new = frozenset(now) if was is None else was & now if sure else was | now
                    if new != was:
                        held[goal] = new
                        work.append(goal)
            out.append(held)
        return out

    def direct(self, pc, register):
        wanted = {register}
        for at in range(pc - 4, max(pc - 80, 0), -4):
            w = self.words[at >> 2]
            if at + 4 in self.landings or w >> 26 & 31 == 5 or w >> 24 in (0x54, 0xD6): return None
            if w & 31 not in wanted or w >> 22 in (0x3E4, 0x2A4): continue
            if at in self.ties and w >> 22 == 0x244:
                group = self.groups.get(self.ties[at][1])
                return group if group in self.tables and group not in self.shown and self.ties[at][1] == group else None
            wanted.discard(w & 31)
            if w >> 22 == 0x3E5 or w >> 21 == 0x458: wanted.add(w >> 5 & 31)
            elif w >> 21 == 0x7C3 or w >> 21 == 0x7C3 & ~1: wanted |= {w >> 5 & 31, w >> 16 & 31}
            elif w >> 24 in (0x8B, 0xAA): wanted |= {w >> 5 & 31, w >> 16 & 31} - {31}
            elif w >> 24 in (0x92, 0xD3, 0x91): wanted.add(w >> 5 & 31)
            else: return None
        return None

    def source(self, pc, register):
        for at in range(pc - 4, max(pc - 80, 0), -4):
            w = self.words[at >> 2]
            if w >> 22 == 0x3E5 and w & 31 == register: return (w >> 10 & 0xFFF) * 8, w >> 5 & 31
            if at in self.starts or w >> 26 & 31 == 5 or w >> 24 in (0x54, 0xD6) or w & 31 == register or w >> 27 & 5 == 5 and w >> 25 & 1 == 0 and w >> 10 & 31 == register: return None
        return None

    def sends(self, pc, register):
        table = 22
        for at in range(pc - 4, max(pc - 80, 0), -4):
            w = self.words[at >> 2]
            if w & 0xFFE0FFFF == 0xF8607800 | table << 5 | register: return True
            if w & 0xFFE0FFE0 == 0xAA0003E0 and w & 31 == table: table = w >> 16 & 31
            elif table != 22 and table in (w & 31, w >> 10 & 31) and not (w >> 25 & 5 == 4 and not w >> 22 & 1): return False
            if w & 0xFFE0FFFF == 0xAA0003E0 | register: register = w >> 16 & 31
            elif at + 4 in self.landings or w >> 26 & 31 == 5 or w >> 24 in (0x54, 0xD6): return False
        return False

    def families(self, home):
        ways, out = collections.defaultdict(set), collections.defaultdict(set)
        for i, w in enumerate(self.words):
            goal = 4 * i + 4 * (signed(w & 0x3FFFFFF, 26) if w >> 26 == 5 else signed(w >> 5 & 0x7FFFF, 19) if w >> 24 == 0x54 else 0)
            if goal != 4 * i and 4 * i not in self.ties and 0 <= goal < 4 * len(self.words) and self.whose(goal) != self.whose(4 * i): ways[self.starts[self.whose(4 * i)]].add(self.starts[self.whose(goal)])
        for n, places in home.items(): out[n] |= places
        for turned in (False, True):
            work = [n for n in out if out[n]]
            back = collections.defaultdict(set)
            for n, goals in ways.items():
                for goal in goals: back[goal].add(n)
            fixed = set(work) if turned else set(home)
            while work:
                n = work.pop()
                for m in (back if turned else ways).get(n, ()):
                    if m not in fixed and out[n] - out[m]:
                        out[m] |= out[n]
                        work.append(m)
        return out

    def brought(self, number, turns):
        goal, out = self.places[number], set()
        callers = {self.whose(4 * i) for i, w in enumerate(self.words) if w >> 26 == 37 and 4 * i not in self.ties and 4 * i + 4 * signed(w & 0x3FFFFFF, 26) == goal}
        for low in callers:
            n = bisect.bisect_right(self.bounds, low)
            named = {self.ties[pc][1] for pc in range(low, self.bounds[n] if n < len(self.bounds) else 4 * len(self.words), 4) if pc in self.ties} & turns
            if not named: return None
            out |= named
        return out

    def spilled(self, pc, register):
        found, low = self.source(pc, register), self.whose(pc)
        if not found or found[1] != SP: return None
        slot, fields, frames = found[0], set(), 0
        for at in range(low, self.bounds[bisect.bisect_right(self.bounds, low)] if low != self.bounds[-1] else 4 * len(self.words), 4):
            w = self.words[at >> 2]
            if w >> 24 in (0x91, 0xD1) and w >> 5 & 31 in (SP, 29) and w & 31 not in (SP, 29) and (w >> 5 & 31 == 29 or (w >> 10 & 0xFFF) << (12 if w >> 22 & 1 else 0) <= slot): return None
            frames += w >> 24 in (0xD1, 0xCB) and w & 31 == SP
            if frames > 1: return None
            if w >> 27 & 5 != 5 or w >> 25 & 1 or w >> 5 & 31 != SP or w >> 22 & 1: continue
            wide = w >> 27 & 7 == 5
            if not wide and w >> 24 & 1 == 0 and w >> 21 & 1: return None
            start, size = ((w >> 15 & 127) * 8, 16) if w >> 22 == 0x2A4 else ((w >> 10 & 0xFFF) * 8, 8) if w >> 22 == 0x3E4 else (None, 0)
            if start is None:
                scale = (2 + (w >> 30 & 3 if w >> 26 & 1 else w >> 31 & 1)) if wide else w >> 30 | (4 if w >> 26 & 1 and w >> 23 & 1 else 0)
                start, size = (signed(w >> 15 & 127, 7) << scale, 2 << scale) if wide else ((w >> 10 & 0xFFF) << scale, 1 << scale) if w >> 24 & 1 else (signed(w >> 12 & 511, 9), 16)
                if start < slot + 8 and slot < start + size: return None
            elif start < slot + 8 and slot < start + size:
                if (slot - start) % 8: return None
                kept = self.source(at, w >> 10 & 31 if slot > start else w & 31)
                fields.add(kept[0] if kept and kept[0] >= FAR and kept[1] != SP else None)
        return fields.pop() if len(fields) == 1 else None

    def turns(self, number):
        at = self.places[number]
        n = bisect.bisect_right(self.bounds, at)
        return any(w & 0xFFE0FFE0 == 0xF8607AC0 for w in self.words[at >> 2:self.bounds[n] >> 2 if n < len(self.bounds) else None])

    def aimed(self, tie):
        kind, goal, plus = tie
        if plus or goal[0] not in ("function", "outside"): raise Open("call with a relocation that is not understood")
        return self.places[goal[1]] if goal[0] == "function" else goal[1]

    def word(self, pc):
        if not 0 <= pc < 4 * len(self.words): raise Open(f"runs out of the code at {pc:x}")
        return self.words[pc >> 2]

    def constant(self, at, size):
        at = signed(at, 64)
        if not 0 <= at <= len(self.code) - size or any(i in self.ties for i in range(at & ~3, at + size, 4)): return None
        return int.from_bytes(self.code[at:at + size], "little")

    def heads(self):
        out = collections.Counter()
        for i, w in enumerate(self.words):
            pc, goal = 4 * i, None
            if w >> 26 == 5: goal = pc + 4 * signed(w & 0x3FFFFFF, 26)
            elif w >> 24 == 0x54 or w >> 25 & 63 == 26: goal = pc + 4 * signed(w >> 5 & 0x7FFFF, 19)
            elif w >> 25 & 63 == 27: goal = pc + 4 * signed(w >> 5 & 0x3FFF, 14)
            if goal is not None and pc not in self.ties and (goal in self.starts or w >> 26 == 5 or 0 <= goal < 4 * len(self.words) and self.whose(goal) == self.whose(pc)): out[goal] += 1
        return out

    def merges(self):
        out = set()
        for goal, times in self.heads().items():
            w = self.words[goal - 4 >> 2] if 4 <= goal <= 4 * len(self.words) else 0
            if times > 1 or goal in self.starts or not (w >> 26 == 5 or w & 0xFFFFFC1F in (0xD61F0000, 0xD65F0000) or w & 0xFFE0001F == 0xD4200000): out.add(goal)
        return out

    def loops(self):
        out = set()
        for i, w in enumerate(self.words):
            far = signed(w & 0x3FFFFFF, 26) if w >> 26 == 5 else signed(w >> 5 & 0x7FFFF, 19) if w >> 24 == 0x54 or w >> 25 & 63 == 26 else signed(w >> 5 & 0x3FFF, 14) if w >> 25 & 63 == 27 else 1
            if far <= 0 and not self.leaves(i + far): out.add(4 * i + 4 * far)
        return out

    def leaves(self, i):
        while 0 <= i < len(self.words) and self.words[i] >> 26 != 5 and self.words[i] >> 24 not in (0x54, 0x34, 0x35, 0x36, 0x37, 0xB4, 0xB5, 0xB6, 0xB7):
            if self.words[i] & 0xFFFFFC1F in (0xD61F0000, 0xD65F0000): return True
            i += 1
        return False

    def whose(self, pc): return self.bounds[bisect.bisect_right(self.bounds, pc) - 1]


class Terms:
    def __init__(self, key, need, answer, keeps):
        self.key = key
        self.need, self.answer, self.failed, self.keeps, self.asks, self.users = set(need), set(answer), set(answer), set(keeps), False, set()
        self.answer.add(CF)
        self.touched = set(PASSED)
        self.unpassed, self.unmade = (set(PASSED | {CF}), set(PASSED | {CF})), (set(PASSED | {CF}), set(PASSED | {CF}))
        self.certain, self.takes, self.empty = set(PASSED | {CF}), set(need), set(PASSED)
        self.parts, self.wholes = [], []

    def set_of(self, which): return getattr(self, which) if type(which) is str else getattr(self, which[0])[which[1]]


class Facts(dict):
    alone = passed = 0

    def learn(self, v, e, value):
        node = v.nodes[e]
        if node[0] == "!": return self.learn(v, node[1], 1 - value)
        if node[0] == "b": return self.learn(v, node[1], value)
        self[e] = value
        if node[0] == "both" and value:
            self.learn(v, node[1], 1)
            self.learn(v, node[2], 1)

    def truth(self, v, e):
        node = v.nodes[e]
        kind = node[0]
        if kind == "c": return node[1]
        if kind == "!":
            found = self.truth(v, node[1])
            return None if found is None else 1 - found
        if kind == "b": return self.truth(v, node[1])
        found = self.get(e)
        if found is not None: return found
        if kind == "both":
            x, y = self.truth(v, node[1]), self.truth(v, node[2])
            return 0 if x == 0 or y == 0 else 1 if x == 1 and y == 1 else None
        if kind == "alike":
            x, y = self.truth(v, node[1]), self.truth(v, node[2])
            return None if x is None or y is None else int(x == y)
        if kind == "pick":
            x = self.truth(v, node[1])
            return None if x is None else self.truth(v, node[2 if x else 3])
        if kind == "ge":
            far = v.add(node[2], node[3], -1)
            if self.truth(v, v.is_zero(v.short(far) if node[1] == 32 else far)): return 1
        return None

    def plain(self, v, a):
        if v.nodes[a][0] == "c": return a
        found = self.truth(v, a)
        return a if found is None else v.const(found)


class Different(Exception): pass


LAST = 102
FLAGS = (NF, ZF, CF, VF)
PARTS = ("need", "answer", "failed", "empty", "keeps", "certain", "touched", "takes", ("unpassed", 0), ("unpassed", 1), ("unmade", 0), ("unmade", 1))
TAKES = {name: count for count, names in enumerate(("_abort ___errno_location ___error _fork _pthread_self",
    "__exit _alarm _clock_gettime_nsec_np _close _getenv _pthread_attr_destroy _pthread_attr_init _getauxval _pthread_get_stackaddr_np _pthread_get_stacksize_np _pthread_key_delete _strlen",
    "__tlv_atexit _dup2 _getcwd _getentropy _getrlimit _munmap _nanosleep _pthread_getattr_np _pthread_join _pthread_key_create _pthread_setspecific _sigaltstack",
    "___cxa_thread_atexit_impl _lseek _madvise _mprotect _openat _os_sync_wake_by_address_all _os_sync_wake_by_address_any _poll _pthread_attr_setstack _read _sigaction _write",
    "_os_sync_wait_on_address _pread _pthread_create _wait4", "", "_mmap _os_sync_wait_on_address_with_timeout")) for name in names.split()}


def own_functions():
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "../engine/outside.h")) as header:
        for name, takes in re.findall(r"^\w[\w *]*?\b(own_\w+)\(([^()]*)\);", header.read(), re.M): TAKES["_" + name] = 0 if takes == "void" else takes.count(",") + 1


own_functions()
TAKES.update({name[1:]: count for name, count in TAKES.items()})
OUTSIDE = Terms("outside", range(0, 8), PASSED, KEPT)
OUTSIDE.answer, OUTSIDE.failed, OUTSIDE.empty, OUTSIDE.certain = {0}, {0}, {0}, {0}
OUTSIDE.unpassed, OUTSIDE.unmade = ({0}, {0}), (set(), set())


def name_of(loc):
    if loc < 31: return f"x{loc}"
    if loc < 100: return "sp" if loc == SP else f"v{loc - LO}" if loc < HI else f"v{loc - HI}.high" if loc < NF else "nzcv"[loc - NF]
    return "memory"


def named_in(w):
    out = {w & 31, w >> 5 & 31}
    if w >> 27 & 7 == 5: return out | {w >> 10 & 31}
    if w >> 22 == 0x354: return {w & 31}
    return out if w >> 27 & 7 == 7 and (w >> 24 & 1 or not w >> 21 & 1) or w >> 26 & 7 == 4 else out | {w >> 10 & 31, w >> 16 & 31}


class Watched(list):
    def __getitem__(self, i):
        self.took |= 1 << i
        return list.__getitem__(self, i)

    def __setitem__(self, i, value):
        self.gave |= 1 << i
        list.__setitem__(self, i, value)


def mask_of(locs): return sum(1 << loc for loc in locs)


class Uses:
    def __init__(self, check):
        self.check, self.side, self.known = check, check.a, {}
        self.v = Values()
        self.side.text, self.side.saved, self.side.shows = self.v.make(("base", "text", "a")), set(), False
        self.start = [self.v.make(("in", i)) for i in range(LAST)]
        self.turning = check.turning
        self.start[SP], self.start[SLOTS] = self.v.stack, {}
        self.handed = mask_of((*range(8), CF, *KEPT, *range(LO, LO + 8), *range(HI, HI + 8)))
        self.handed |= self.handed << 128
        self.everything, self.loose = mask_of(set(range(NF)) - {SP} | {CF}), mask_of(set(range(NF)) - KEPT - {SP, 29, 30, 18} | {CF})
        image, count = self.side.image, len(check.terms)
        self.need, self.out, self.writes, self.rows, self.users, self.sites = [0] * count, [0] * count, [0] * count, {}, collections.defaultdict(set), collections.defaultdict(set)
        self.group_need, self.group_out, self.asks, self.flagged = {}, {}, {}, set()
        self.groups = [[] for _ in range(count)]
        self.whoever = [*check.whoever.parts, *(terms for whole in check.fields.values() for terms in whole.parts), *(check.terms[number] for number in check.closed)]
        for terms in self.whoever: self.groups[terms.key].append("whoever")
        for whole in (check.whoever, *check.tables.values()):
            self.group_need[whole.key] = self.group_out[whole.key] = 0
            for terms in whole.parts if whole is not check.whoever else (): self.groups[terms.key].append(whole.key)
        for n, at in enumerate(image.bounds): self.rows[image.starts[at]] = self.blocks(at, image.bounds[n + 1] if n + 1 < len(image.bounds) else 4 * len(image.words))
        self.spread_writes()
        self.spread_changes()
        self.settle()

    def effect(self, pc):
        side = self.side
        try: op = side.at(pc)
        except Open: return None, 0, 0, None
        key = side.image.words[pc >> 2], pc in side.image.ties
        if type(op) is tuple:
            if op[0] == "if":
                found = self.known.get(key)
                if found is None:
                    s = self.fresh()
                    op[2](self.v, s)
                    found = self.known[key] = s.took
                return op[0], found & self.everything, 0, op[1]
            goal = self.check.direct.get(pc) if op[0] == "ask" else op[1]
            return op[0], 1 << op[1] & self.everything if op[0] in ("ask", "leap") else 0, 0, goal
        found = self.known.get(key)
        if found is None:
            s = self.fresh()
            try: op(self.v, s)
            except Open: s.took = 0
            w = key[0]
            if w & 0xFFE0001F == 0xD4000001 and not self.side.image.linux: s.took = 0
            found = self.known[key] = (s.took | s.took >> 32 & mask_of(range(LO, HI))) & self.everything, s.gave & self.everything
        return None, *found, None

    def fresh(self):
        s = Watched(self.start)
        s.took = s.gave = 0
        self.v.stacks = {}
        return s

    def blocks(self, low, high):
        words = self.side.image.words
        held = {goal + 4 * i for pc in range(low, high, 4) for w in (words[pc >> 2],) if w >> 27 & 7 == 3 and w >> 24 & 3 == 0 and w >> 30 < 3 and pc not in self.side.image.ties for goal in (pc + 4 * signed(w >> 5 & 0x7FFFF, 19),) if low <= goal < high for i in range((1, 2, 4 if w >> 26 & 1 else 1)[w >> 30])}
        rows, heads = [(None, 0, 0, None) if pc in held else self.effect(pc) for pc in range(low, high, 4)], {low}
        copies = {i for i in range(len(rows)) if self.copies(low + 4 * i)}
        full = 0
        for i, row in enumerate(rows): full |= 0 if i in copies else row[1]
        for i in copies:
            w = self.side.image.words[low + 4 * i >> 2]
            if not full >> HI + (w & 31) & 1: rows[i] = None, rows[i][1] & ~(1 << HI + (w >> 5 & 31)), rows[i][2], None
        for i, (kind, _, _, goal) in enumerate(rows):
            if kind == "if" or kind in ("jump", "call") and type(goal) is int:
                if low < goal < high: heads.add(goal)
            if kind: heads.add(low + 4 * i + 4)
        turns, image = set(), self.side.image
        if any(kind == "leap" for kind, _, _, _ in rows):
            for pc in range(low, high, 4):
                w = image.words[pc >> 2]
                goal = pc + signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21)
                if w >> 24 & 159 == 16 and low < goal < high and goal % 4 == 0:
                    try: turns.update(self.check.goals_of(self.side, None, goal, goal))
                    except Open: pass
        heads |= turns
        out, order = {}, sorted(x for x in heads if x < high)
        for n, at in enumerate(order):
            end = order[n + 1] if n + 1 < len(order) else high
            took = gave = 0
            for kind, use, made, goal in rows[at - low >> 2:end - low >> 2]:
                took |= use & ~gave
                gave |= made
            inside = [x for x in ((goal,) if type(goal) is int and kind in ("if", "jump", "call") else ()) if low < x < high or x == low and kind == "if"]
            tail = goal if kind in ("jump", "if", "call") and not inside or kind == "ask" else "turn" if kind == "leap" and turns else None
            if kind == "leap" and self.changes_stack(end - 4): kind, tail = "switch", None
            if kind not in ("jump", "ret", "trap", "leap", "switch") and end < high: inside.append(end)
            out[at] = took, gave, kind, tail, inside
            if kind in ("ask", "call"): self.asks[at] = end - 4
        return order[::-1], out, low, turns

    def changes_stack(self, pc):
        words = self.side.image.words
        return self.side.image.starts[self.side.image.whose(pc)] in self.turning and words[pc - 4 >> 2] & 0xFFC07FFF == 0xA8C003FD | (words[pc >> 2] >> 5 & 31) << 10

    def copies(self, pc):
        w = self.side.image.words[pc >> 2]
        return w & 0xFFE0FC00 == 0x4EA01C00 and w >> 5 & 31 == w >> 16 & 31

    def spread_writes(self):
        image, callers = self.side.image, collections.defaultdict(set)
        for n, (_, blocks, _, _) in self.rows.items():
            for _, gave, kind, tail, inside in blocks.values():
                if kind == "call" and inside and blocks[inside[-1]][2] == "trap" and image.words[inside[-1] >> 2] >> 21 == 0x6A1: continue
                self.writes[n] |= gave & self.loose
                if tail != "turn" and (kind in ("ask", "leap", "switch") or type(tail) is str): self.writes[n] |= self.loose
                elif tail in image.starts: callers[image.starts[tail]].add(n)
        work = set(self.rows)
        while work:
            n = work.pop()
            for m in callers[n]:
                if self.writes[n] & ~self.writes[m]:
                    self.writes[m] |= self.writes[n]
                    work.add(m)

    def spread_changes(self):
        image, callers, saved = self.side.image, collections.defaultdict(set), {}
        self.changes, kept = [0] * len(self.need), mask_of(KEPT)
        for n, (order, blocks, low, _) in self.rows.items():
            if n in self.turning: saved[n] = 0; continue
            saves = 0
            for pc in range(low, order[0] + 4 * 400, 4):
                if pc != low and pc in image.starts or pc >= 4 * len(image.words): break
                w = image.words[pc >> 2]
                if w >> 25 & 5 == 4 and w >> 5 & 31 == 31 and not w >> 22 & 1:
                    vector = LO if w >> 26 & 1 else 0
                    saves |= 1 << (w & 31) + vector
                    if w >> 27 & 7 == 5: saves |= 1 << (w >> 10 & 31) + vector
            saved[n] = saves
            for _, gave, kind, tail, inside in blocks.values():
                self.changes[n] |= gave & kept & ~saves
                if tail in image.starts and not (kind == "call" and inside and blocks[inside[-1]][2] == "trap"): callers[image.starts[tail]].add(n)
        work = set(self.rows)
        while work:
            n = work.pop()
            for m in callers[n]:
                if self.changes[n] & ~saved[m] & ~self.changes[m]:
                    self.changes[m] |= self.changes[n] & ~saved[m]
                    work.add(m)

    def settle(self):
        image, work, live, allowed = self.side.image, set(self.rows), {}, [mask_of(terms.need) for terms in self.check.terms]
        rank = {n: i for i, n in enumerate(self.check.order())}
        while work:
            batch, work = sorted(work, key=rank.get), set()
            for n in batch:
                order, blocks, low, orphans = self.rows[n]
                home, moved = self.check.home.get(n), True
                while moved:
                    moved = False
                    for at in order:
                        took, gave, kind, tail, inside = blocks[at]
                        gave |= gave << 128
                        after = 0
                        whole = self.check.tables.get(tail) if kind == "ask" and type(tail) is tuple else home
                        group = whole.key if whole else "whoever"
                        for x in inside: after |= live.get(x, 0)
                        if (after | after >> 128) >> CF & 1 and at in self.asks: self.flagged.add(self.asks[at])
                        if kind == "ret": after = self.out[n]
                        elif tail == "turn":
                            for x in orphans: after |= live.get(x, 0)
                        elif kind == "switch": after = 3 << 128
                        elif kind in ("ask", "leap"):
                            if kind == "leap": after = self.out[n]
                            if after & self.everything & self.handed & ~self.group_out[group]:
                                self.group_out[group] |= after & self.everything & self.handed
                                for m in {t.key for t in (whole.parts if whole else self.whoever)}:
                                    if self.back(after, m): work.add(m)
                            self.users[group].add(n)
                            after = after & ~(self.loose | self.loose << 128) | (self.group_need[group] & ~(self.loose if n in self.turning else 0) | (3 if n in self.turning else 0)) << 128
                        elif type(tail) is str: after = after & ~(self.loose | self.loose << 128) | mask_of(range(TAKES.get(tail, 8)))
                        elif tail in image.starts:
                            m = image.starts[tail]
                            if kind != "call": after |= self.out[n]
                            self.users[m].add(n)
                            if self.back(after, m): work.add(m)
                            after = (after if kind == "if" else after & ~(self.writes[m] | self.writes[m] << 128)) | self.need[m]
                        elif tail is not None: after = 0
                        new = after & ~gave | took
                        if new != live.get(at, 0): live[at], moved = new, True
                new = live.get(low, 0) & self.handed
                new = self.plausible(new) & (allowed[n] | allowed[n] << 128)
                if new & ~self.need[n]:
                    self.need[n] |= new
                    work |= self.users[n]
                    for group in self.groups[n]:
                        if (new | new >> 128) & self.everything & ~self.group_need[group]:
                            self.group_need[group] |= (new | new >> 128) & self.everything
                            work |= self.users[group]

    def passes(self, n):
        order, blocks, low, orphans = self.rows[n]
        check, starts, came, waits, out = self.check, self.side.image.starts, {}, [(low, mask_of(PASSED | {CF}))], 0
        while waits:
            at, held = waits.pop()
            held &= ~came.get(at, 0)
            if not held: continue
            came[at] = came.get(at, 0) | held
            _, gave, kind, tail, inside = blocks[at]
            held &= ~gave
            goals = [(x, held) for x in inside]
            if tail == "turn": goals += [(x, held) for x in orphans]
            elif kind == "switch": out |= held & ~3
            elif kind in ("ret", "ask", "leap") or type(tail) is str: out |= held
            elif tail in starts:
                terms = check.terms[starts[tail]]
                left = held & ~mask_of(terms.unpassed[0] & terms.unpassed[1])
                if kind != "call": out |= left
                else: goals = [(x, left) for x in inside]
            waits += goals
        return {loc for loc in PASSED | {CF} if out >> loc & 1}

    def lives(self, n, lost):
        order, blocks, low, orphans = self.rows[n]
        check, live, moved = self.check, {}, True
        whole = [check.whoever, check.everyone, *check.fields.values(), *check.tables.values(), *(check.all[key] for key in check.asked)]
        called, given = mask_of(set().union(*(terms.need for terms in whole))), mask_of((check.terms[n].answer | check.terms[n].failed) - lost)
        while moved:
            moved = False
            for at in order:
                took, gave, kind, tail, inside = blocks[at]
                after = 0
                for x in inside: after |= live.get(x, 0)
                if kind == "ret": after = given
                elif tail == "turn":
                    for x in orphans: after |= live.get(x, 0)
                elif kind == "switch": after = 3
                elif kind in ("ask", "leap"):
                    if (after if kind == "ask" else given) & self.loose & ~mask_of(set.intersection(*(terms.answer & terms.failed for terms in whole if terms.parts))): return None
                    after = after & ~self.loose | called
                elif type(tail) is str: after = after & ~self.loose | mask_of(range(TAKES.get(tail, 8)))
                elif tail in self.side.image.starts:
                    m = self.side.image.starts[tail]
                    terms = check.terms[m]
                    if kind != "call": after |= given
                    if kind != "if" and after & self.writes[m] & ~mask_of(terms.answer & terms.failed & (terms.empty | {CF})): return None
                    after = (after if kind == "if" else after & ~self.writes[m]) | mask_of(terms.need)
                elif tail is not None: after = 0
                new = after & ~gave | took
                if new != live.get(at, 0): live[at], moved = new, True
        return live.get(low, 0)

    def plausible(self, mask):
        for loc in range(LO, LO + 8):
            if loc > LO and not (mask | mask >> 128) >> max(loc - 2, LO) & 3: mask &= ~(1 << loc | 1 << loc + 128)
            if not (mask | mask >> 128) >> loc & 1: mask &= ~(1 << loc + 32 | 1 << loc + 160)
        return mask

    def back(self, after, m):
        after = self.plausible(after | after >> 128 & 3) & self.writes[m] & self.handed
        if not after & ~self.out[m]: return False
        self.out[m] |= after
        return True

    def tell(self):
        locs = lambda mask: {i for i in (*range(NF), CF) if (mask | mask >> 128) >> i & 1}
        for n in self.rows:
            terms = self.check.terms[n]
            terms.need, terms.answer = terms.need & locs(self.need[n]), terms.answer & locs(self.out[n])
            if not terms.wholes: terms.answer |= KEPT
            terms.failed = set(terms.answer)
            terms.certain &= terms.answer
            terms.keeps -= locs(self.changes[n])
            terms.takes = locs(self.need[n] & self.everything)
            for i in (0, 1):
                terms.unmade[i].difference_update(locs(self.writes[n]), KEPT, (18, CF))
                terms.unpassed[i].intersection_update(terms.answer)
            terms.empty = set(terms.answer)
        for whole in (self.check.whoever, self.check.everyone, *self.check.fields.values(), *self.check.tables.values()):
            whole.need, whole.answer = set().union(*(t.need for t in whole.parts)), whole.answer & locs((0 if whole.key in self.check.reached else self.group_out["whoever"]) | self.group_out.get(whole.key, 0))
            whole.failed = set(whole.answer)
            whole.certain &= whole.answer
            whole.keeps.intersection_update(*(t.keeps for t in whole.parts))
            for i in (0, 1):
                whole.unmade[i].intersection_update(*(t.unmade[i] for t in whole.parts))
                whole.unpassed[i].intersection_update(whole.answer)


class Check:
    def __init__(self, before, after):
        self.a, self.b = Side(before, "a"), Side(after, "b")
        self.a.other, self.b.other = self.b, self.a
        self.merges, self.goals, self.loops = before.merges(), set(after.heads()), before.loops()
        self.terms = [Terms(i, ARGUMENTS, PASSED, KEPT) for i in range(len(before.functions))]
        self.outside = {name: Terms(name, range(TAKES.get(name, 8)), {0}, KEPT) for name in sorted({"a foreign function", *before.stubs.values()})}
        for terms in self.outside.values(): terms.failed, terms.empty, terms.certain, terms.unpassed, terms.unmade = {0}, {0}, {0}, ({0}, {0}), (set(), set())
        for terms in self.outside.values(): terms.answer.discard(CF)
        self.all = {terms.key: terms for terms in (OUTSIDE, *self.terms, *self.outside.values())}
        for number in before.places:
            if self.equal_words(number): before.steady.add(number), after.steady.add(number)
        turns = {place for place, members in before.tables.items() if 2 * sum(before.turns(i) for i in members) > len(members)}
        shown = {place for place in before.tables if place in before.shown | after.shown}
        self.hidden = set(before.tables) - turns - shown
        self.turns = turns
        before.landings = set(before.heads())
        self.direct = {4 * i: before.direct(4 * i, w >> 5 & 31) for i, w in enumerate(before.words) if w & 0xFFFFFC1F == 0xD63F0000}
        self.reached = reached = self.hidden & set(self.direct.values())
        homes = collections.defaultdict(set)
        for place in turns:
            for member in before.tables[place]: homes[member].add(place)
        families = before.families(homes)
        called = {before.starts[goal] for goal in (4 * i + 4 * signed(w & 0x3FFFFFF, 26) for i, w in enumerate(before.words) if w >> 26 == 37 and 4 * i not in before.ties) if goal in before.starts}
        held, kept = before.fields(STATE, {number for number, places in families.items() if places} - called)
        self.fields = {field: self.together(f"the field {field} of the state", {i for i, x in held.items() if x == field} | kept[field]) for field in sorted(kept)}
        self.spilled = {4 * i: self.fields.get(before.spilled(4 * i, w >> 5 & 31)) for i, w in enumerate(before.words) if w & 0xFFFFFC1F == 0xD63F0000}
        self.frames, self.turning = {}, {before.starts[before.whose(4 * i)] for i, w in enumerate(before.words) if w & 0xFFFFFC1F == 0x9100001F and w >> 5 & 31 != 29 or w == 0xD4000001}
        spots = collections.defaultdict(list)
        for at, (_, goal, _) in sorted(before.ties.items()):
            if goal[0] == "function" and before.words[at >> 2] >> 26 & 31 != 5: spots[goal[1]].append(at)
        self.closed = {number for number, places in spots.items() if all(self.close(places[i:i + 2]) or self.hands_on(places[i:i + 2]) for i in range(0, len(places), 2))}
        named = (before.named | after.named) - held.keys() - self.closed
        self.everyone = self.together("shown", named | {i for place in shown - turns for i in before.tables[place]})
        self.whoever = self.together("whoever", named | {i for place, members in before.tables.items() if place not in turns | reached for i in members})
        for i in {i for place in turns for i in before.tables[place]}: self.terms[i].need, self.terms[i].certain = set(ARGUMENTS - set(range(1, 16))), {CF, 0, *KEPT}
        self.tables = {place: self.together(place, members) for place, members in before.tables.items()}
        for place in turns: self.tables[place].certain = {CF, 0, *KEPT}
        self.home = {}
        for place, members in before.tables.items():
            for member in members: self.home[member] = None if member in self.home else self.tables[place]
        self.sent, self.handlers = {}, {number for number, home in self.home.items() if home}
        for i, w in enumerate(before.words):
            if w & 0xFFFFFC1F != 0xD61F0000 or not before.sends(4 * i, w >> 5 & 31): continue
            number = before.starts[before.whose(4 * i)]
            places = tuple(sorted(families.get(number) or before.brought(number, turns) or turns))
            if len(places) == 1: self.sent[4 * i] = self.tables[places[0]]
            else:
                if places not in self.tables:
                    self.tables[places] = self.together(places, {member for place in places for member in before.tables[place]})
                    self.tables[places].certain = {CF, 0, *KEPT}
                self.sent[4 * i] = self.tables[places]
            if not self.home.get(number): self.home[number] = self.sent[4 * i]
        self.later, self.odds, self.downward, self.refused, self.rounds = [], {}, 0, {}, 0
        self.again, self.found, self.why, self.alike_words = set(), {}, {}, set()
        self.asked, self.feeds, self.open = {}, collections.defaultdict(set), set()
        self.likes = {}
        self.uses = Uses(self)
        self.uses.tell()
        self.unflagged = {pc for pc in self.uses.asks.values() if pc not in self.uses.flagged}
        self.wanted = [(set(terms.need), set(terms.answer)) for terms in self.terms]

    def together(self, key, members):
        whole = self.all[key] = Terms(key, ARGUMENTS, PASSED, KEPT)
        for i in members:
            whole.parts.append(self.terms[i])
            self.terms[i].wholes.append(whole)
        return whole

    def lose(self, terms, *loss): self.lost.append((terms.key, *loss))

    def regret(self, a): self.regrets += self.v.nodes[a][0] not in ("in", "k", "got", "perhaps")

    def drop(self, terms, which, loc, why):
        kept = terms.set_of(which)
        if loc not in kept: return
        if terms.key in self.outside:
            if which == "need": self.refused[terms.key, which, loc] = [why], []
            return
        kept.discard(loc)
        self.why.setdefault((terms.key, which, loc), why)
        if which == "touched": return
        if which == "empty":
            if terms.wholes: self.drop(terms, "answer", loc, why)
            self.again |= terms.users
            return
        self.downward += 1 if which == "need" else -1
        if which != "need": self.again |= terms.users
        elif type(terms.key) is int: self.again.add(terms.key)
        if which in ("answer", "failed") and terms.wholes: self.later.append((terms, which, loc, why))
        else:
            for other in terms.parts if which == "need" else () if which in ("certain", "touched") else terms.wholes: self.drop(other, which, loc, why)

    def widen(self):
        waiting, self.later, losses = self.later, [], collections.OrderedDict()
        for n, odds in sorted(self.odds.items()):
            for _, pc, key, loc, *shown in sorted(odds, key=str):
                if loc in self.all[key].need: losses.setdefault((key, "need", loc), []).append((n, (pc, 0), *shown[1:]))
        for loss in waiting:
            terms, which, loc, why = loss
            if loc not in terms.touched and loc not in terms.need: self.later.append(loss); continue
            for whole in terms.wholes:
                if loc in whole.set_of(which): losses.setdefault((whole.key, which, loc), []).append(why)
        losses = [(loss, whys) for loss, whys in losses.items() if loss not in self.refused]
        waits = [losses] if losses else []
        alike = collections.OrderedDict()
        while waits or alike:
            if not waits:
                waits = [some for some in ([loss for loss in rows if loss[0] in self.refused] for rows in alike.values()) if len(some) > 1]
                alike.clear()
                continue
            some = waits.pop()
            held = self.held()
            for (key, which, loc), whys in some: self.drop(self.all[key], which, loc, whys[0])
            if self.fix(set(self.found)):
                for loss, _ in some: self.refused.pop(loss, None)
                continue
            broke = sorted(self.found.keys() - held[1].keys())
            self.restore(held)
            if len({loss[1:] for loss, _ in some}) == 1 and all(loss in self.refused for loss, _ in some): continue
            if len(some) > 1: waits += [some[len(some) // 2:], some[:len(some) // 2]]
            else:
                self.refused[some[0][0]] = some[0][1], broke
                alike.setdefault(some[0][0][1:], []).append(some[0])
        return bool(losses)

    def held(self):
        parts = [[set(terms.set_of(which)) for which in PARTS] + [terms.asks, set(terms.users), list(terms.wholes), list(terms.parts)] for terms in self.all.values()]
        return parts, dict(self.found), dict(self.odds), set(self.hidden), set(self.alike_words), list(self.later), dict(self.why), dict(self.asked), {key: set(goals) for key, goals in self.feeds.items()}, set(self.open)

    def restore(self, held):
        parts, self.found, self.odds, self.hidden, self.alike_words, self.later, self.why, asked, feeds, self.open = held
        for key in self.asked.keys() - asked.keys(): del self.all[key]
        self.asked, self.feeds = asked, collections.defaultdict(set, feeds)
        for terms, (*sets, terms.asks, terms.users, terms.wholes, terms.parts) in zip(self.all.values(), parts):
            for which, kept in zip(PARTS, sets):
                now = terms.set_of(which)
                now.clear()
                now.update(kept)
        self.again = set()

    def show_table(self, place, why):
        if place not in self.hidden: return
        self.hidden.discard(place)
        for whole in (self.everyone, self.whoever, *(self.all[key] for key in sorted(self.open) if key[1] not in self.turning)): self.join(whole, [self.terms[i] for i in self.a.image.tables[place]], why)

    def ask_for(self, key):
        if key in self.asked: return
        _, number, *way = key
        self.asked[key] = tuple(way)
        self.together(key, ()).failed.add(CF)
        self.again |= {number} | self.terms[number].users
        if self.a.image.places[number] in self.a.image.entries: self.give(key, None, (number, (0, 0), "called from outside", ""))

    def give(self, key, what, why):
        whole = self.all[key]
        if what is None or what == "lost":
            self.open.add(key)
            if what: self.join(whole, self.whoever.parts, why)
            self.join(whole, [self.outside["a foreign function"]] if key[1] in self.turning else self.whoever.parts, why)
        elif type(what) is tuple:
            self.ask_for(what)
            self.feeds[what].add(key)
            if what in self.open: self.give(key, None, why)
            else: self.join(whole, self.all[what].parts, why)
        else: self.join(whole, [self.all[what]], why)

    def join(self, whole, members, why):
        members = [terms for terms in members if terms not in whole.parts]
        if not members: return
        for terms in members:
            whole.parts.append(terms)
            terms.wholes.append(whole)
            for which in ("answer", "failed", "keeps", ("unpassed", 0), ("unpassed", 1), ("unmade", 0), ("unmade", 1)):
                for loc in whole.set_of(which) - terms.set_of(which):
                    if which in ("answer", "failed"): self.later.append((terms, which, loc, why))
                    else: self.drop(whole, which, loc, why)
            for loc in terms.need - whole.need: self.drop(terms, "need", loc, why)
            if terms.asks and not whole.asks:
                whole.asks = True
                self.again |= whole.users
        for key in sorted(self.feeds.get(whole.key, ())):
            if whole.key in self.open: self.give(key, None, why)
            else: self.join(self.all[key], members, why)

    def way_in(self, a):
        v = self.v
        node, c = v.nodes[a], None
        if self.terms[self.number].wholes or self.number in self.home: return None
        if node[0] == "ld" and node[2] == 8:
            c, terms = v.linear(node[3])
            if len(terms) != 1 or terms[0][1] != 1: return None
            memory, node = node[1], v.nodes[terms[0][0]]
            while self.number in self.turning and v.nodes[memory][0] == "st":
                _, places = v.linear(v.nodes[memory][3])
                if len(places) != 1 or v.nodes[places[0][0]][:2] != ("in", 1) or node[:2] == ("in", 1): return None
                memory = v.nodes[memory][1]
            if v.nodes[memory] != ("in", MEM): return None
        return ("handed", self.number, node[1], c) if node[0] == "in" and node[1] < 31 else None

    def named(self, a):
        c, terms = self.v.linear(a)
        nodes = [self.v.nodes[t] for t, k in terms if k == 1]
        if c or not 0 < len(nodes) == len(terms) < 3 or any(node[0] != "base" or node[1] not in ("page", "place") for node in nodes) or len({node[3:] for node in nodes}) > 1 or nodes[0][4]: return None
        return nodes[0][3][1] if nodes[0][3][0] == "function" else self.a.image.stubs.get(nodes[0][3])

    def left(self, s, address):
        v, memory = self.v, s[MEM]
        off = v.offset(address)
        if off in s[SLOTS]: return s[SLOTS][off]
        while off is not None and v.nodes[memory][0] == "st":
            _, before, size, place, value = v.nodes[memory]
            if place == address and size == 8: return value
            if v.offset(place) is None and not self.private(self.number) and not self.early(place) or v.offset(place) is not None and not v.apart(address, 8, place, size): break
            memory = before
        return None

    def close(self, places):
        words = self.a.image.words
        if len(places) != 2 or places[1] != places[0] + 4: return False
        x, y, z = words[places[0] >> 2:(places[0] >> 2) + 3]
        return x >> 24 & 159 == 144 and y >> 22 == 0x244 and x & 31 == y & 31 == y >> 5 & 31 and (z == 0xD63F0000 | (x & 31) << 5 or z >> 22 == 0x3E4 and z & 31 == x & 31 and z >> 5 & 31 == SP and self.private(self.a.image.starts[self.a.image.whose(places[0])]))

    def hands_on(self, places):
        image = self.a.image
        if len(places) != 2 or places[1] != places[0] + 4 or image.words[places[1] >> 2] >> 22 != 0x244: return False
        register = image.words[places[1] >> 2] & 31
        return self.only_calls(places[1] + 4, frozenset({register}), {}) == frozenset()

    def only_calls(self, first, given, known):
        if (first, given) in known: return known[first, given]
        known[first, given], gives, saved, seen, opens = None, set(), set(), set(), first
        image, waits = self.a.image, [(first, given | {("to", SP, 0)})]
        while first in image.starts and image.words[opens >> 2] >> 26 & 31 != 5 and image.words[opens >> 2] >> 25 not in (0x2A, 0x6B, 0x1A, 0x1B, 0x5A, 0x5B): opens += 4
        while waits:
            pc, held = waits.pop()
            if (pc, held) in seen: continue
            seen.add((pc, held))
            w, whole = image.words[pc >> 2], {x for x in held if type(x) is int}
            low, base, places = w & 31, w >> 5 & 31, {x[1]: x[2] for x in held - whole if x[0] == "to"}
            slots, far = {x[1] for x in held - whole if x[0] == "slot"}, {x[1] for x in held - whole if x[0] == "far"}
            if not whole and not slots and not far: continue
            leads = whole | far | (places.keys() - {SP} if slots else set())
            stays = {x for x in held if type(x) is int and x > 18 or type(x) is tuple and (x[0] == "slot" or x[1] > 18)}
            free = lambda *lost: {x for x in held if (x if type(x) is int else SP if x[0] == "slot" else x[1]) not in {*lost} - {SP}}
            above = lambda some, at: {x for x in some if type(x) is int or x[0] != "slot" or x[1] >= at}
            if w >> 26 & 31 == 5:
                goal, more = pc + 4 * signed(w & 0x3FFFFFF, 26), stays
                if pc in image.ties:
                    if any(x < TAKES.get(image.ties[pc][1][1], 8) for x in leads): return None
                elif image.inner[0] < goal < image.inner[1]: continue
                elif w >> 31 == 0 and (goal not in image.starts or places.get(SP) != 0):
                    waits.append((goal, held))
                    continue
                else:
                    taken = whole | {x for x in held - whole if x[0] == "far" and x[1] != 29} | {("far", r, slot - at) for r, at in places.items() if r not in (SP, 29) for slot in slots}
                    back = self.only_calls(goal, frozenset(taken), known) if taken else set()
                    if back is None: return None
                    more = stays - whole | back
                    if w >> 31 == 0: gives |= back
                if w >> 31 == 0: continue
            elif w & 0xFFDFFC1F == 0xD61F0000:
                if any(x < 8 and (x != base or x not in whole) for x in leads): return None
                if w >> 21 & 1 == 0: continue
                more = stays
            elif w & 0xFFFFFC1F == 0xD65F0000:
                gives |= whole
                continue
            elif w & 0xFFE0001F == 0xD4200000: continue
            elif w >> 24 == 0x54 or w >> 25 & 63 in (26, 27):
                if w >> 24 != 0x54 and low in whole: return None
                waits.append((pc + 4 * signed(*((w >> 5 & 0x3FFF, 14) if w >> 25 & 63 == 27 else (w >> 5 & 0x7FFFF, 19))), held))
                more = held
            elif w & 0xFFE0FFE0 == 0xAA0003E0:
                of = w >> 16 & 31
                more = free(low) | {low if type(x) is int else (x[0], low, x[2]) for x in held if x == of or x in held - whole and x[0] != "slot" and x[1] == of != SP}
            elif w >> 24 in (0x91, 0xD1) and base in places:
                at = places[base] + ((w >> 10 & 0xFFF) << (w >> 22 & 1) * 12) * (1 if w >> 24 == 0x91 else -1)
                more = free(low) - {("to", low, places.get(low))} | {("to", low, at)}
                if low == SP: more = above(more, at)
            elif w >> 24 in (0x91, 0xD1) and low == SP:
                if slots: return None
                more = held - {("to", SP, places.get(SP))} | {("to", SP, -M32)}
            elif w >> 27 & 5 == 5 and not w >> 25 & 1:
                pair, wide = w >> 27 & 7 == 5, w >> 26 & 1
                load, more = w >> 22 & (1 if pair or wide else 3), set(held)
                size = 4 << (w >> 30 if wide else w >> 31) if pair else 16 if wide and w >> 23 & 1 else 1 << (w >> 30)
                names = () if wide or w >> 22 == 0x3E6 else (low, w >> 10 & 31) if pair else (low,)
                at = signed(w >> 15 & 127, 7) * size if pair else (w >> 10 & 0xFFF) * size if w >> 24 & 1 else signed(w >> 12 & 511, 9) if not w >> 21 & 1 else None
                step = at if (w >> 23 & 1 if pair else w >> 24 & 1 == 0 and w >> 21 & 1 == 0 and w >> 10 & 1) else 0
                if step and not (w >> 24 & 1 if pair else w >> 11 & 1): at = 0
                kept = {slot - places[base] for slot in slots} if base in places else {x[2] for x in held - whole if x[0] == "far" and x[1] == base}
                if base in whole or at is None and (kept or w >> 16 & 31 in whole or not load and low in leads): return None
                if load:
                    more = free(*names)
                    for i, k in ((i, k) for i in range(1 + pair) for k in kept if at is not None and k - size < at + i * size < k + 8):
                        if at + i * size != k or size != 8 or not names: return None
                        more.add(names[i])
                elif at is not None:
                    for i, name in enumerate(names):
                        if name > 18 and pc < opens and base == SP:
                            saved |= {name} & whole
                            more &= free(name)
                        elif name in leads:
                            if name not in whole or size != 8 or base not in places: return None
                            more.add(("slot", places[base] + at + i * size))
                if step and base in places:
                    more = more - {("to", base, places[base])} | {("to", base, places[base] + step)}
                    if base == SP: more = above(more, places[SP] + step)
                elif step: more -= {x for x in more if type(x) is tuple and x[0] != "slot" and x[1] == base}
            elif w >> 25 & 7 == 7:
                plain = w & 0x5F20FC00 == 0x1E200000 or w & 0x9FE08400 == 0x0E000400
                if plain and base in leads: return None
                more = free(low) if plain else held
            elif w >> 21 in (0x459, 0x659) and SP in (low, base): return None
            elif not named_in(w) & (leads | places.keys()) - {SP}: more = held
            elif w >> 25 & 7 == 5 and w >> 21 & 255 != 0xD2 and not leads & {base, w >> 10 & 31, w >> 16 & 31} - {SP}: more = free(low)
            elif w >> 24 & 159 == 144 or w >> 23 & 63 == 37 and w >> 29 & 3 != 3: more = free(low)
            elif w >> 23 & 63 in (34, 36, 38) and base not in leads and base not in places: more = free(low)
            else: return None
            waits.append((pc + 4, frozenset(more)))
        known[first, given] = frozenset(gives | saved)
        return known[first, given]

    def private(self, number):
        image, low = self.a.image, self.a.image.places[number]
        if number not in self.frames:
            shown, n = False, bisect.bisect_right(image.bounds, low)
            for pc in range(low, image.bounds[n] if n < len(image.bounds) else 4 * len(image.words), 4):
                w = image.words[pc >> 2]
                if w >> 22 not in (0x244, 0x245, 0x344, 0x345) or w >> 5 & 31 not in (SP, 29) or w & 31 in (SP, 29): continue
                after = next((at for at in range(pc + 4, pc + 40, 4) if image.words[at >> 2] >> 26 & 31 == 5 or image.words[at >> 2] >> 25 in (0x2A, 0x6B)), None)
                goal = after and image.words[after >> 2] >> 26 == 37 and after not in image.ties and image.starts.get(after + 4 * signed(image.words[after >> 2] & 0x3FFFFFF, 26))
                shown |= goal is None or goal is False or goal not in self.turning
            self.frames[number] = not shown
        return self.frames[number]

    def early(self, a, depth=12):
        node = self.v.nodes[a]
        if not depth or node[0] in ("k", "got", "done", "perhaps", "torn") or node == ("base", "stack"): return False
        if node[0] == "+": return all(self.early(t, depth - 1) for t, _ in node[2])
        if node[0] in ("c", "in", "base"): return True
        parts = self.parts_in(node)
        return bool(parts) and all(self.early(node[i], depth - 1) for i in parts)

    def parts_in(self, node):
        found = {"ld": (1, 3), "st": (1, 3, 4), "z": (1,), "b": (1,), "!": (1,), "ez": (1,), "both": (1, 2), "alike": (1, 2), "sx": (2,), "ge": (2, 3), "carry": (2, 3), "done": (3,), "got": (2,), "sync": (2,)}.get(node[0])
        return found if found is not None else {"op": range(4, len(node)), "&": (2,), "if": (2, 3, 4), "logic": (3, 4), "lane": (4,), "low": (3,), "shift": (5,), "movk": (4,), "field": (6,)}.get(node[1], ()) if node[0] in "XW" else ()

    def given(self, a):
        node = self.v.nodes[a]
        if a == self.v.zero: return set()
        goal = self.named(a)
        if goal is not None: return {goal}
        if node[:2] == ("X", "if"): return self.given(node[3]) | self.given(node[4])
        return {self.way_in(a)}

    def ways_of(self, number): return [key for key in self.asked if key[1] == number] if self.asked else ()

    def tell(self, a, own=None):
        v, waits = self.v, [a]
        while waits:
            node = v.nodes[waits.pop()]
            if node[0] == "ld" and node[2] == 8: node = v.nodes[node[3]]
            elif node[:2] == ("X", "if"): waits += node[3:]
            for t in (t for t, _ in node[2]) if node[0] == "+" else (v.ids[node],):
                node = v.nodes[t]
                if node[:2] == ("base", "place"):
                    place = self.a.image.groups.get(node[3])
                    if place in self.hidden and place != own: self.told.add(place)

    def aims(self, a):
        v = self.v
        node = v.nodes[a]
        goal = self.named(a)
        if goal is not None: return self.all[goal]
        key = self.way_in(a)
        if key in self.asked: return self.all[key]
        if key:
            self.told.add(key)
            raise Asks
        if node[0] != "ld" or node[2] != 8: return self.whoever if node[0] != "in" and node[:2] != ("base", "place") else self.everyone
        c, terms = v.linear(node[3])
        places = [t for t, k in terms if k == 1]
        if v.make(("in", 22)) in places and self.home.get(self.number): return self.home[self.number]
        for t in places:
            node = v.nodes[t]
            if node[:2] == ("base", "place") and (node[3][0], node[3][1]) in self.tables and not node[4]: return self.tables[node[3][0], node[3][1]]
        if len(terms) == 1 and len(places) == 1 and (c >= FAR and places[0] != v.stack or places == [v.make(("in", STATE))]) and c in self.fields: return self.fields[c]
        if any(v.nodes[t][0] == "in" and v.nodes[t][1] in KEPT for t in places): return self.whoever
        return self.everyone

    def advance(self, side, s, pc, facts, stops, seen):
        v, first, starts = self.v, True, side.image.starts
        v.stacks = side.stacks
        for _ in range(20000):
            if not first and pc in stops:
                if seen is None: return pc, ("merge",)
                seen.append((pc, list(s)))
            first = False
            op = ("ret", 30) if pc == AWAY else ("jump", AWAY - pc) if pc < AWAY else side.at(pc)
            if type(op) is not tuple:
                op(v, s)
                pc += 4
                if pc in starts: raise Open(f"runs into another function at {pc:x}")
                continue
            kind = op[0]
            if kind == "if":
                e = op[2](v, s)
                known = facts.truth(v, e)
                goal = AWAY - op[1] if starts.get(op[1], self.number) != self.number else op[1]
                if known is None: return pc, ("if", e, goal, pc + 4)
                pc = goal if known else pc + 4
            elif kind == "jump":
                if type(op[1]) is str or op[1] in starts: return pc, ("call", op[1])
                pc = op[1]
            elif kind == "call":
                s[30] = v.plus(side.text, pc + 4)
                if type(op[1]) is str or op[1] in starts: return pc, ("call", op[1])
                pc = op[1]
            elif kind == "ask":
                goal = s[op[1]]
                s[30] = v.plus(side.text, pc + 4)
                return pc, ("ask", goal)
            elif kind == "ret":
                back = self.code(side, s[op[1]])
                if back is None:
                    if s[op[1]] != side.back: raise Open(f"returns to an unknown place at {pc:x}")
                    return pc, ("ret",)
                pc = back
            elif kind == "leap":
                goal = self.code(side, s[op[1]])
                if goal is None: return pc, self.table(side, s[op[1]], facts) or ("ask", s[op[1]])
                pc = goal
            else: return pc, op
        raise Open("a path without an end")

    def code(self, side, a):
        v = self.v
        node = v.nodes[a]
        if node[:2] == ("base", "inside"): return side.image.places[node[2]] + node[3]
        if node[:2] == ("base", "moved"): return side.image.taken_places(node[2])[node[3]]
        return signed(node[1], 64) if node[0] == "+" and node[2] == ((side.text, 1),) else None

    def table(self, side, a, facts):
        v = self.v
        c, terms = v.linear(a)
        if len(terms) != 2 or (side.text, 1) not in terms: return None
        (t, k), = [x for x in terms if x[0] != side.text]
        node = v.nodes[t]
        if k != 1 or node[:2] != ("sx", 32): return None
        node = v.nodes[node[2]]
        if node[0] != "ld" or node[2] != 4: return None
        first, terms = v.linear(node[3])
        rest = [x for x in terms if x[0] != side.text]
        if len(rest) != 1 or len(terms) != 2 or rest[0][1] != 4: return None
        index = rest[0][0]
        count = None
        for e, value in facts.items():
            fact = v.nodes[e]
            if value: continue
            if fact[0] == "both":
                more = [v.nodes[x] for x in fact[1:] if v.nodes[x][0] == "ge"]
                if len(more) != 1: continue
                fact, extra = more[0], 1
                same = v.opposite(v.is_zero(v.short(v.add(fact[2], fact[3], -1)) if fact[1] == 32 else v.add(fact[2], fact[3], -1)))
                if same not in v.nodes[e][1:]: continue
            elif fact[0] == "ge": extra = 0
            else: continue
            top = v.number(fact[3])
            if fact[2] == index and top is not None and (count is None or top + extra < count): count = top + extra
        shift = signed(first - c & M64, 64)
        return "table", (index, shift), None if shift else count, c, c

    def goals_of(self, side, count, base, first):
        image, base, first = side.image, signed(base, 64), signed(first, 64)
        at = bisect.bisect_right(image.bounds, first)
        low, high = image.bounds[at - 1], image.bounds[at] if at < len(image.bounds) else 4 * len(image.words)
        end = min([x for x in self.heads_of(image, low, high) if x > first] or [high])
        goals, i = [], 0
        while i < count if count is not None else first + 4 * i < end:
            far = image.constant(first + 4 * i, 4)
            goal = None if far is None else base + signed(far, 32)
            if goal is None or count is None and (far & 3 or not low <= goal < high): raise Open("a table that is not understood")
            if goal > first: end = min(end, goal)
            goals.append(goal)
            i += 1
        return goals

    def heads_of(self, image, low, high):
        out = []
        for pc in range(low, high, 4):
            w = image.words[pc >> 2]
            if w >> 24 == 0x54 or w >> 25 & 63 == 26: out.append(pc + 4 * signed(w >> 5 & 0x7FFFF, 19))
            elif w >> 26 == 5: out.append(pc + 4 * signed(w & 0x3FFFFFF, 26))
            elif w >> 25 & 63 == 27: out.append(pc + 4 * signed(w >> 5 & 0x3FFF, 14))
            elif w >> 24 & 159 == 16: out.append(pc + signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21))
        return out

    def same(self, facts, x, y): return x == y and x not in self.v.loose or x != y and facts.plain(self.v, x) == facts.plain(self.v, y)

    def perhaps(self, loc):
        made = self.v.make(("perhaps", -loc))
        self.v.loose.add(made)
        return made

    def is_through(self, sa, sb, loc):
        if sa[loc] == sb[loc]: return sa[loc] in self.v.loose and self.v.nodes[sa[loc]][1] == -loc
        return sa[loc] == self.a.entry[loc] and sb[loc] == self.b.entry[loc]

    def fresh(self, side, need):
        v, mark = self.v, side.mark
        side.text = v.make(("base", "text", mark))
        s = [v.make(("in", i) if i in need else ("in", i, mark, i in self.terms[self.number].takes)) for i in range(LAST)]
        s[SP], s[MEM], s[SLOTS] = v.stack, v.make(("in", MEM)), {}
        side.entry, side.back = list(s), s[30]
        side.saved = {s[i] for i in (*KEPT, 29, 30)}
        side.stacks = {}
        side.asks = side.shows = side.fills = False
        side.left = set()
        return s

    def function(self, number):
        first, best, self.used = None, None, set()
        for way in range(6):
            for self.careful in (0, 1):
                self.way, self.lost, self.stacked, self.told, self.odd, self.regrets = way, [], False, set(), set(), 0
                try: out = self.attempt(number)
                except Loose: continue
                except Asks: return number, None, [], False, self.told, self.used, set()
                break
            if out is None and (best is None or self.regrets < best[0]): best = self.regrets, (number, "", self.lost, self.stacked, self.told, self.used, self.odd)
            if best and not best[0]: return best[1]
            first = first or out
        if best: return best[1]
        return number, "words" if self.same_words(number) else first, [], self.stacked, set(), self.used, set()

    def settle(self, number, out, lost, stacked, told, used, odd):
        self.odds[number] = odd
        terms = self.terms[number]
        for key in used: self.all[key].users.add(number)
        if out and out != "words": self.found[number] = out
        else: self.found.pop(number, None)
        if out == "words":
            self.alike_words.add(number)
            for goal in self.equal_words(number): self.terms[goal].users.add(number)
            passed = self.uses.passes(number)
            for which in ("certain", "touched", ("unpassed", 0), ("unpassed", 1)):
                for loc in list(terms.set_of(which) & passed if type(which) is tuple else terms.set_of(which)): self.drop(terms, which, loc, (number, (0, 0), "words", ""))
            for which in ("answer", "failed"):
                for loc in self.lacking(number): self.drop(terms, which, loc, (number, (0, 0), "words", ""))
        if stacked and not terms.asks:
            for one in (terms, *terms.wholes):
                one.asks = True
                self.again |= one.users
        for key, *loss in lost: self.drop(self.all[key], *loss)
        for place in sorted(told, key=str):
            if place[0] == "handed": self.ask_for(place)
            elif place[0] == "gives": self.give(*place[1:], (number, (0, 0), "handed on", ""))
            else: self.show_table(place, (number, (0, 0), "table", ""))

    def attempt(self, number):
        v = self.v = Values()
        self.number = number
        terms, a, b = self.terms[number], self.a, self.b
        if number in self.handlers: v.code, v.frame = v.make(("in", 20)), v.make(("in", 21))
        self.gone_back = set()
        cuts, merges, turns = {}, self.merges if self.way < 4 else self.loops, 0
        work = [((a.image.places[number], self.fresh(a, terms.need)), (b.image.places[number], self.fresh(b, terms.need)), Facts(), True)]
        try:
            while work:
                turns += 1
                if turns > 40000: raise Open("too many ways through")
                item = work.pop()
                if len(item) == 1:
                    key, = item
                    cut = cuts[key]
                    if not cut[2]: continue
                    cut[2] = False
                    work.append((*self.revive(key, cut), Facts(), True))
                    continue
                (pa, sa), (pb, sb), facts, inside = item
                self.spot = pa, pb
                pa, ea = self.advance(a, sa, pa, facts, merges, None) if inside or pa not in merges else (pa, ("merge",))
                self.spot = pa, pb
                if ea[0] == "merge":
                    seen = [(pb, list(sb))]
                    try: self.advance(b, sb, pb, facts, self.goals, seen)
                    except Open: pass
                    pb, sb = max(seen, key=lambda x: self.fitting(cuts, pa, sa, *x))
                    if (sa[MEM] != sb[MEM] or self.ahead(a.image, pa)[:1] != self.ahead(b.image, pb)[:1]) and facts.passed < (8, 2, 0, 24, 0, 2)[self.way] and (pa, pb) not in cuts:
                        facts.passed += 1
                        work.append(((pa, sa), (pb, sb), facts, True))
                        continue
                    self.cut(cuts, work, pa, sa, pb, sb, facts)
                    continue
                pb, eb = self.advance(b, sb, pb, facts, (), None)
                self.spot = pa, pb
                self.meet(work, pa, sa, ea, pb, sb, eb, facts)
            if not a.left | b.left <= self.gone_back: raise Open("a place to return to is left and never gone back to")
            self.stacked = a.asks or b.asks
        except (Open, Different) as e: return "undecided" if type(e) is Open else "different", str(e), self.spot

    def fitting(self, cuts, pa, sa, pb, sb):
        state = sum(map(int.__eq__, sa[:SLOTS], sb[:SLOTS])) + 60 * (sa[MEM] == sb[MEM]) + len(sa[SLOTS].items() & sb[SLOTS].items())
        if self.way in (1, 5): return state, self.alike(pa, pb)
        if self.way == 2: return self.alike(pa, pb), state
        if self.way == 3: return (pa, pb) in cuts, state
        return (pa, pb) in cuts, self.alike(pa, pb) + state

    def alike(self, pa, pb):
        found = self.likes.get((pa, pb))
        if found is None:
            p, q = self.ahead(self.a.image, pa), self.ahead(self.b.image, pb)
            x, y = set(p), set(q)
            found = self.likes[pa, pb] = 320 * len(x & y) // (len(x) + len(y) or 1) + 60 * (p[:1] == q[:1])
        return found

    def ahead(self, image, pc):
        out, jumps = [], 0
        while len(out) < 8 and jumps < 40 and 0 <= pc < 4 * len(image.words):
            w = image.words[pc >> 2]
            if w >> 26 == 5 and pc not in image.ties:
                goal = pc + 4 * signed(w & 0x3FFFFFF, 26)
                if goal not in image.starts:
                    pc, jumps = goal, jumps + 1
                    continue
            out.append(w & 0xFC000000 if w >> 26 & 31 == 5 else w & 0xFF00001F if w >> 24 == 0x54 or w >> 25 & 63 == 26 else w & 0xFFF8001F if w >> 25 & 63 == 27 else w)
            if w & 0xFFFFFC1F in (0xD61F0000, 0xD65F0000) or w & 0xFFE0001F == 0xD4200000: break
            pc += 4
        return out

    def equal_words(self, number):
        rows = [(image, image.places[number]) for image in (self.a.image, self.b.image)]
        ends = [image.bounds[bisect.bisect_right(image.bounds, at)] if at != image.bounds[-1] else 4 * len(image.words) for image, at in rows]
        calls = set()
        for i in range(0, min(end - at for end, (_, at) in zip(ends, rows)), 4):
            x, y = (self.word_in(image, at, at + i, end) for (image, at), end in zip(rows, ends))
            if x != y: return None
            if type(x[1]) is tuple and x[1][0] == "function": calls.add(x[1][1])
        return calls | {number}

    def lacking(self, number): return self.wanted[number][0] - self.terms[number].need - (self.terms[number].keeps & KEPT)

    def same_words(self, number):
        if number not in self.a.image.steady: return False
        if self.a.image.places[number] == self.a.image.inner[0]: return not self.lacking(number) & (KEPT | {0})
        lives = self.equal_words(number) and self.uses.lives(number, self.lacking(number))
        return lives is not None and not lives & mask_of(self.lacking(number))

    def word_in(self, image, start, pc, end):
        w, goal = image.words[pc >> 2], None
        if pc in image.ties: return w & (0xFC000000 if w >> 26 & 31 == 5 else M32), image.ties[pc]
        if w >> 26 & 31 == 5: goal, mask = pc + 4 * signed(w & 0x3FFFFFF, 26), 0xFC000000
        elif w >> 24 == 0x54 or w >> 25 & 63 == 26: goal, mask = pc + 4 * signed(w >> 5 & 0x7FFFF, 19), 0xFF00001F
        elif w >> 25 & 63 == 27: goal, mask = pc + 4 * signed(w >> 5 & 0x3FFF, 14), 0xFFF8001F
        elif w >> 24 & 159 == 16: goal, mask = pc + signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21), 0x9F00001F
        if goal is None: return w, None
        if start <= goal < end: return w & mask, goal - start
        return (w & mask, ("function", image.starts[goal])) if goal in image.starts else (w, "other")

    def unset(self, a):
        node = self.v.nodes[a]
        return len(node) == {"in": 4, "got": 5}.get(node[0]) and not node[-1]

    def choose(self, sa, sb):
        for loc in range(MEM):
            if sa[loc] != sb[loc] and loc not in (29, 30, SP) and self.unset(sa[loc]) and sa[loc] != self.a.entry[loc]: sa[loc] = sb[loc]

    def cut(self, cuts, work, pa, sa, pb, sb, facts):
        v = self.v
        nodes = v.nodes
        for s in (sa, sb):
            for f in FLAGS: s[f] = facts.plain(v, s[f])
        fixed = self.fixed
        if self.left_place(self.a, sa) or self.left_place(self.b, sb): raise Open("a place to return to is left without a change of the stack")
        self.choose(sa, sb)
        self.owned = self.put_by(sa)
        whole = sa[:SLOTS] + sb[:SLOTS]
        for x in sa[:MEM]:
            if nodes[x][0] in ("ld", "X"): self.tell(x)
        key, cut = (pa, pb), cuts.get((pa, pb))
        if cut is None:
            first = {}
            classes = [-1 - x if nodes[x][0] in ("c", "in", "base") or nodes[x][0] == "+" and fixed(x) else first.setdefault(x, i) for i, x in enumerate(whole)]
            limits = {i: self.bits(x) | (i < SLOTS and self.fits(x, whole[SLOTS + i])) << 1 for x, i in first.items()}
            cuts[key] = [classes, limits, True, sa[SLOTS], sb[SLOTS]]
            work.append((key,))
            return
        old, limits, waits, qa, qb = cut
        forced = False
        if self.careful == 0:
            for loc in PASSED:
                i, j = loc, SLOTS + loc
                if old[i] == -1 - whole[i] and old[j] == -1 - whole[j]: continue
                was = old[i] == old[j] < 0 and -1 - old[i] in v.loose or old[i] == -1 - self.a.entry[loc] and old[j] == -1 - self.b.entry[loc] and old[i] != old[j]
                now = whole[i] != whole[j] and self.is_through(sa, sb, loc) or whole[i] in v.loose
                if was and (now or whole[i] == whole[j]) or now and old[i] == old[j]:
                    one = self.perhaps(loc)
                    whole[i] = whole[j] = one
                    if old[i] != -1 - one:
                        old = list(old)
                        old[i] = old[j] = -1 - one
                        forced = True
        first, classes, bits = {}, [], {}
        for i, x in enumerate(whole):
            was = old[i]
            if was == -1 - x: classes.append(was); continue
            n = first.get((was, x))
            if n is None:
                n = first[was, x] = i
                now, then = self.bits(x), limits[was] if was >= 0 else self.bits(-1 - was)
                fits = i < SLOTS and self.fits(x, whole[SLOTS + i])
                if fits: fits = old[SLOTS + i] == was or then >> 1 & 1 and old[SLOTS + i] == SLOTS + was if was >= 0 else self.fits(-1 - was, -1 - old[SLOTS + i] if old[SLOTS + i] < 0 else None)
                bits[i] = (max(now >> 2, then >> 2) if now >> 2 and then >> 2 else 0) << 2 | bool(fits) << 1 | now & then & 1
            classes.append(n)
        na = qa if qa == sa[SLOTS] else dict(qa.items() & sa[SLOTS].items())
        nb = qb if qb == sb[SLOTS] else dict(qb.items() & sb[SLOTS].items())
        if forced or classes != old or bits != limits or len(na) != len(qa) or len(nb) != len(qb):
            cuts[key] = [classes, bits, True, na, nb]
            work.append((key,))

    def fixed(self, x):
        terms = self.v.nodes[x][2]
        return len(terms) == 1 and terms[0][1] == 1 and self.v.nodes[terms[0][0]][0] in ("base", "in") or all(self.v.nodes[t][0] == "base" for t, _ in terms)

    def bits(self, x): return (self.v.limit(x) or 0) << 2 | self.v.is_short(x)

    def revive(self, key, cut):
        make = self.v.make
        s = [-1 - n if n < 0 else make(("k", n, cut[1][n])) for n in cut[0]]
        return (key[0], s[:SLOTS] + [dict(cut[3])]), (key[1], s[SLOTS:] + [dict(cut[4])])

    def meet(self, work, pa, sa, ea, pb, sb, eb, facts):
        v, a, b = self.v, self.a, self.b
        if ea[0] == "if" or eb[0] == "if":
            e, alone = ea[1] if ea[0] == "if" else eb[1], facts.alone + (ea[:2] != eb[:2])
            if alone > 24: raise Different(f"the branches depend on something else: {self.unlike(ea[1], eb[1]) if ea[0] == eb[0] == 'if' else self.show(e)}")
            for value in (1, 0):
                more = Facts(facts)
                more.alone, more.passed = alone, facts.passed
                more.learn(v, e, value)
                inside = ea[0] != "if"
                work.append(((pa if inside else ea[2] if value else ea[3], list(sa)), (pb if inside or eb[0] != "if" or eb[1] != e else eb[2] if value else eb[3], list(sb)), more, inside))
            return
        if ea[0] != eb[0]: raise Different(f"{ea[0]} became {eb[0]}")
        if not self.same(facts, sa[MEM], sb[MEM]): raise Different(f"the writes to memory before this {ea[0]} differ: {self.unlike(sa[MEM], sb[MEM])}")
        left = [self.left_place(side, s) for side, s in ((a, sa), (b, sb))]
        if left != [None, None] and (None in left or ea[0] != "ask" or a.image.words[pa >> 2] & 0xFFFFFC1F != 0xD61F0000): raise Open("a place to return to is left without a change of the stack")
        if ea[0] == "trap":
            if ea[1] != eb[1]: raise Different("another trap")
            return
        if ea[0] == "table":
            if ea[1] != eb[1]: raise Different(f"another table: {self.show(ea[1][0])} and {self.show(eb[1][0])}")
            ga = self.goals_of(a, *ea[2:])
            for goal in dict.fromkeys(zip(ga, self.goals_of(b, len(ga), *eb[3:]))):
                self.merges.add(goal[0])
                work.append(((goal[0], list(sa)), (goal[1], list(sb)), facts, False))
            return
        if ea[0] == "ret": return self.leave(sa, sb, facts)
        goal = None
        if ea[0] == "ask":
            if ea[1] != eb[1]: raise Different(f"another place is called: {self.unlike(ea[1], eb[1])}")
            terms = self.spilled.get(pa) or self.sent.get(pa) or self.aims(ea[1])
        elif type(ea[1]) is str or type(eb[1]) is str:
            if ea[1] != eb[1]: raise Different(f"calls {ea[1]} or {eb[1]}")
            terms, goal = OUTSIDE, ea[1]
        else:
            goal = a.image.starts[ea[1]]
            if goal != b.image.starts[eb[1]]: raise Different(f"calls {a.image.names[goal]} or {b.image.names[b.image.starts[eb[1]]]}")
            terms = self.terms[goal]
        self.used.add(terms.key)
        outside = terms is OUTSIDE or terms.key in self.outside
        if outside and goal is None: goal = terms.key
        if type(goal) is int:
            for key in self.ways_of(goal):
                _, _, register, at = key
                handed = sa[register] if at is None else self.left(sa, v.plus(sa[register], at))
                whole = self.all[key]
                for what in {"lost"} if handed is None else self.given(handed):
                    if what is None: known = key in self.open
                    elif what == "lost": known = self.whoever.parts[-1] in whole.parts and key in self.open
                    elif type(what) is tuple: known = key in self.feeds.get(what, ())
                    else: known = self.all[what] in whole.parts
                    if not known: self.told.add(("gives", key, what))
        x, y = self.height(a, sa), self.height(b, sb)
        if x is None or y is None: raise Open("a call with an unknown stack")
        if x != y:
            if terms.asks or outside and (a.fills or b.fills): raise Different(f"the stack is at {x} and at {y} for a function that reads arguments there")
            if a.shows or b.shows: raise Open("frames of different sizes whose addresses are known elsewhere")
        if (a.shows or b.shows) and not sb[SLOTS].keys() <= sa[SLOTS].keys(): raise Open("registers are saved in other places while addresses of the frame are known elsewhere")
        self.choose(sa, sb)
        if self.hidden:
            for loc in terms.need:
                if loc not in KEPT and (ea[0] != "ask" or sa[loc] != ea[1]): self.tell(sa[loc], terms.key)
            memory = v.nodes[sa[MEM]]
            while memory[0] == "st":
                self.tell(memory[4])
                memory = v.nodes[memory[1]]
        self.owned = self.put_by(sa)
        for loc in [loc for loc in terms.need if (not outside or loc < TAKES.get(goal, 8)) and not self.same(facts, sa[loc], sb[loc])]:
            if type(terms.key) is not int and self.fits(sa[loc], sb[loc]): continue
            if outside:
                if not self.stale(sa[loc]): raise Different(f"{name_of(loc)} differs for {goal}: {self.show(sa[loc])} and {self.show(sb[loc])}")
            elif sa[loc] in v.loose and v.nodes[sa[loc]][1] != -loc: raise Loose
            elif type(terms.key) is not int: self.odd.add((self.number, pa, terms.key, loc, self.show(ea[1]), self.show(sa[loc]), self.show(sb[loc])))
            else:
                self.regret(sa[loc])
                self.lose(terms, "need", loc, (self.number, self.spot, sa[loc] and self.show(sa[loc]), self.show(sb[loc])))
        done = v.make(("done", pa, goal, sa[MEM], ea[1] if ea[0] == "ask" else 0))
        alike = {loc for loc in PASSED | {CF} if self.same(facts, sa[loc], sb[loc])}
        maybe = self.careful == 0
        goes = {loc for loc in PASSED if self.is_through(sa, sb, loc)} if maybe else ()
        ways = [None] if CF not in terms.answer or terms.answer - {CF} == terms.failed - {CF} and terms.unpassed[0] == terms.unpassed[1] and terms.unmade[0] == terms.unmade[1] or pa in self.unflagged else [0, 1]
        full = terms.answer & (terms.empty | {CF})
        trusted = KEPT if type(terms.key) is not int and terms.key not in self.outside and terms is not OUTSIDE and terms.key not in self.turns and terms not in self.sent.values() else ()
        for way, bare in [(way, bare) for way in ways for bare in ((0, 1) if way != 1 and full != terms.answer and 0 in terms.answer else (0,))]:
            ta, tb = (list(sa), list(sb))
            unpassed, unmade = (terms.unpassed[0] & terms.unpassed[1], terms.unmade[0] & terms.unmade[1]) if way is None else (terms.unpassed[way], terms.unmade[way])
            for side, s in ((a, ta), (b, tb)):
                for loc in range(MEM):
                    if loc in terms.keeps or loc in (29, 30, SP): continue
                    if loc in unmade or loc in trusted: continue
                    if loc not in unpassed and loc not in alike and (type(terms.key) is int or loc not in terms.failed & terms.answer):
                        if maybe and loc in goes:
                            s[loc] = self.perhaps(loc)
                            continue
                        s[loc] = v.make(("got", loc, done, side.mark, loc in terms.certain))
                        continue
                    s[loc] = v.make(("got", loc, done) if loc in (terms.failed if way else full if bare or 0 not in terms.answer else terms.answer) else ("got", loc, done, side.mark, loc in terms.certain))
                if bare: s[0] = v.const(0)
                s[MEM] = done
                if way is not None and (CF in unpassed or CF in alike or type(terms.key) is not int): s[CF] = v.const(way)
            if left[0]:
                (ra, ta), (rb, tb) = (self.gone_to(side, s, t, *place, done) for side, s, t, place in ((a, sa, ta, left[0]), (b, sb, tb, left[1])))
                work.append(((ra, ta), (rb, tb), facts, True))
                continue
            ra, rb = self.back(a, ta), self.back(b, tb)
            if ra in a.image.starts or ra != AWAY and self.ends(ra): return
            work.append(((ra, ta), (rb, tb), facts, False))

    def left_place(self, side, s):
        if not side.left: return None
        nodes = self.v.nodes
        node = nodes[s[MEM]]
        while node[0] == "st":
            if node[4] in side.left: return node[3], node[4]
            node = nodes[node[1]]
        return None

    def gone_to(self, side, s, t, address, place, done):
        v = self.v
        spots = {loc: v.nodes[s[loc]][3] for loc in (29, *KEPT) if v.nodes[s[loc]][0] == "ld" and v.nodes[s[loc]][2] == 8}
        if 29 not in spots: raise Open(f"x29 is not read from the stack that is entered: {self.show(s[29])}")
        far = v.add(v.plus(address, -8), spots[29], -1)
        v.stacks = side.stacks
        for loc, spot in spots.items(): t[loc] = side.load(v, s, v.add(spot, far), 8)
        t[SP], t[30] = v.add(s[SP], far), v.make(("got", 30, done))
        if v.offset(t[SP]) is None or v.offset(t[SP]) > OTHER >> 1: raise Open("a place to return to on an unknown stack")
        self.gone_back.add(place)
        return self.code(side, place), t

    def height(self, side, s):
        self.v.stacks = side.stacks
        return self.v.offset(s[SP])

    def unlike(self, a, b):
        nodes = self.v.nodes
        while True:
            x, y = nodes[a], nodes[b]
            if x[0] != y[0] or len(x) != len(y): break
            if x[0] == "+":
                p, q = [dict(z[2]) for z in (x, y)]
                more = [(t, k) for t, k in p.items() if q.get(t) != k], [(t, k) for t, k in q.items() if p.get(t) != k]
                if x[1] != y[1] or len(more[0]) != 1 or len(more[1]) != 1 or more[0][0][1] != more[1][0][1]: break
                a, b = more[0][0][0], more[1][0][0]
                continue
            kinds = {"ld": (1, 3), "st": (1, 3, 4), "z": (1,), "b": (1,), "!": (1,), "ez": (1,), "both": (1, 2), "alike": (1, 2), "sx": (2,), "ge": (2, 3), "carry": (2, 3), "done": (3,), "got": (2,)}.get(x[0], ())
            if x[0] in "XW" and x[1] == y[1]: kinds = {"op": range(4, len(x)), "&": (2,), "if": (2, 3, 4), "logic": (3, 4), "lane": (4,), "low": (3,), "shift": (5,), "movk": (4,), "field": (6,)}.get(x[1], ())
            more = [i for i in range(len(x)) if x[i] != y[i]]
            if len(more) != 1 or more[0] not in kinds: break
            a, b = x[more[0]], y[more[0]]
        return f"{self.show(a)} and {self.show(b)}"

    def ends(self, pc): return pc >= 4 * len(self.a.image.words) or self.a.image.words[pc >> 2] in (0, 0xD503201F) and self.a.image.words[(pc + 15 & ~15) - 4 >> 2] in (0, 0xD503201F)

    def back(self, side, s):
        if s[30] == side.back: return AWAY
        pc = self.code(side, s[30])
        if pc is None: raise Open("a call that returns to an unknown place")
        return pc

    def put_by(self, sa):
        return {self.a.entry[loc] for loc in KEPT} & set(sa[SLOTS].values())

    def idle(self, a):
        node = self.v.nodes[a]
        return self.unset(a) or a in self.owned or node[0] == "got" and len(node) == 5 and node[1] in KEPT or node[0] == "perhaps" and self.unset(self.a.entry[-node[1]])

    def fits(self, a, b):
        if self.idle(a): return True
        if b is None: return False
        x, y = self.v.nodes[a], self.v.nodes[b]
        return a == b and a not in self.v.loose or x[0] == y[0] == "k" and x[2] >> 1 & 1 == 1 and y[1] == x[1] + SLOTS

    def stale(self, a): return self.v.nodes[a][0] == "got" and len(self.v.nodes[a]) == 5

    def leave(self, sa, sb, facts):
        v, a, b, terms = self.v, self.a, self.b, self.terms[self.number]
        if sa[SP] != v.stack or sb[SP] != v.stack: raise Different(f"the stack is at {self.show(sa[SP])} and at {self.show(sb[SP])} on return")
        if sa[29] != a.entry[29] or sb[29] != b.entry[29]: raise Different(f"x29 is not restored: {self.show(sa[29])} and {self.show(sb[29])}")
        unsure = {loc for loc in PASSED if sa[loc] == sb[loc] and sa[loc] in v.loose and v.nodes[sa[loc]][1] == -loc}
        through = {loc for loc in PASSED | {CF} if sa[loc] == a.entry[loc] and sb[loc] == b.entry[loc]} | unsure
        x, y = facts.plain(v, sa[CF]), facts.plain(v, sb[CF])
        way = v.number(x) if x == y else None
        if way is None and CF in terms.answer and not self.same(facts, sa[0], sb[0]): self.regrets += 1
        for loc in {loc for loc in terms.certain if self.unset(sa[loc]) and sa[loc] != a.entry[loc]}: self.lose(terms, "certain", loc, (self.number, self.spot, "", ""))
        for loc in {loc for loc in terms.touched & (terms.answer | terms.failed) if sa[loc] == a.entry[loc]}: self.lose(terms, "touched", loc, (self.number, self.spot, "", ""))
        for one in (way,) if way is not None and CF in terms.answer else (0, 1):
            for loc in terms.unmade[one] & unsure | terms.unmade[one] - through: self.lose(terms, ("unmade", one), loc, (self.number, self.spot, "", ""))
            for loc in terms.unpassed[one] & through - terms.need: self.lose(terms, ("unpassed", one), loc, (self.number, self.spot, "", ""))
        self.choose(sa, sb)
        if self.hidden:
            for loc in range(16): self.tell(sa[loc])
        for loc in list(terms.keeps):
            x, y = sa[loc] == a.entry[loc], sb[loc] == b.entry[loc]
            if x and not y: raise Different(f"{name_of(loc)} is not restored: {self.show(sb[loc])}")
            if not x: self.lose(terms, "keeps", loc, (self.number, self.spot, self.show(sa[loc]), ""))
        if x != y and CF in terms.answer: self.lose(terms, "answer", CF, (self.number, self.spot, self.show(x), self.show(y)))
        for which, no in (("answer", 1), ("failed", 0)):
            if way == no and CF in terms.answer: continue
            for loc in [loc for loc in getattr(terms, which) - terms.keeps - through if loc != CF and not self.same(facts, sa[loc], sb[loc])]:
                if sa[loc] in v.loose and v.nodes[sa[loc]][1] != -loc: raise Loose
                self.regret(sa[loc])
                self.lose(terms, "empty" if which == "answer" and loc and not terms.wholes and sa[0] == sb[0] == v.const(0) else which, loc, (self.number, self.spot, self.show(sa[loc]), self.show(sb[loc])))

    def show(self, a, depth=3):
        node = self.v.nodes[a]
        if node[0] == "c": return hex(node[1])
        if not depth: return "…"
        if node[0] == "+": return "(" + " + ".join([*(self.show(t, depth - 1) + (f"*{signed(k, 64)}" if k != 1 else "") for t, k in node[2]), str(signed(node[1], 64))]) + ")"
        if node[0] in ("in", "k", "base"): return " ".join(map(str, node))
        nested = () if node[0] == "sync" else self.parts_in(node)
        return "[" + " ".join(self.show(x, depth - 1) if i in nested else hex(x) if type(x) is int and x > 4096 else str(x) for i, x in enumerate(node)) + "]"

    def order(self):
        a, out, seen = self.a.image, [], set()
        calls = collections.defaultdict(list)
        for i, w in enumerate(a.words):
            if w >> 26 & 31 == 5 and 4 * i not in a.ties:
                goal = 4 * i + 4 * signed(w & 0x3FFFFFF, 26)
                if goal in a.starts: calls[a.starts[a.whose(4 * i)]].append(a.starts[goal])
        for first in a.places:
            if first in seen: continue
            seen.add(first)
            stack = [(first, iter(calls[first]))]
            while stack:
                n, rest = stack[-1]
                more = next((x for x in rest if x not in seen), None)
                if more is None: out.append(n); stack.pop()
                else: seen.add(more); stack.append((more, iter(calls[more])))
        return out

    def run(self, only=None):
        order = self.order()
        self.rank = {n: i for i, n in enumerate(order)}
        if only is not None:
            for n in order:
                if self.a.image.names[n] in only: self.settle(*self.function(n))
            return self.found
        self.again = set(order)
        while self.again:
            self.fix()
            for key in [key for key in self.asked if not self.all[key].parts]: self.give(key, None, (key[1], (0, 0), "never called", ""))
        while self.widen(): pass
        return self.found

    def fix(self, known=None):
        while self.again:
            batch, self.again = sorted(self.again, key=self.rank.get, reverse=self.downward > 0), set()
            self.downward = 0
            self.rounds += 1
            parts = self.parts_of(batch, JOBS)
            if len(parts) == 1: self.again = self.portion(batch)[1]
            else:
                pipes = []
                for part in parts:
                    out, into = os.pipe()
                    if not os.fork():
                        with os.fdopen(into, "wb") as pipe: pickle.dump(self.portion(part), pipe)
                        os._exit(0)
                    os.close(into)
                    pipes.append(os.fdopen(out, "rb"))
                came = []
                for pipe in pipes: came.append(pickle.load(pipe))
                for _ in pipes: os.wait()
                for records, _ in came:
                    for record in records:
                        for key in record[5]: self.all[key].users.add(record[0])
                again = set()
                for part, (records, more) in zip(parts, came):
                    self.again = set()
                    for record in records: self.settle(*record)
                    again |= self.again - set(part) | more
                self.again = again
            if os.environ.get("LOUD"): print(self.rounds, len(batch), len(self.found), self.downward, f"{time.time() - START:.1f}s", file=sys.stderr, flush=True)
            if known is not None and self.found.keys() - known: return False
        return True

    def portion(self, batch):
        records = []
        for n in batch:
            self.again.discard(n)
            began = time.time()
            records.append(self.function(n))
            if os.environ.get("LOUD") and time.time() - began > 4: print("slow", self.a.image.names[n], records[-1][1], f"{time.time() - began:.1f}s", file=sys.stderr, flush=True)
            self.settle(*records[-1])
        return records, self.again

    def parts_of(self, batch, jobs):
        a = self.a.image
        sizes = [(a.bounds[bisect.bisect_right(a.bounds, a.places[n])] if a.places[n] != a.bounds[-1] else len(a.code)) - a.places[n] + 60 for n in batch]
        share, parts, held = sum(sizes) / (jobs if len(batch) > 40 else 1) + 1, [[]], 0
        for n, size in zip(batch, sizes):
            if held > share:
                parts.append([])
                held = 0
            parts[-1].append(n)
            held += size
        return parts


def compare(before, after):
    out = []
    if before.missing != after.missing: out.append("other symbols from outside")
    if [name for name, _ in before.functions] != [name for name, _ in after.functions]: sys.exit("the functions of the two objects are not the same ones")
    if before.numbers != after.numbers: sys.exit("other functions share a place")
    if len(before.sections) != len(after.sections): sys.exit("the sections of the two objects are not the same ones")
    before.agree(); after.agree()
    spots = collections.defaultdict(set)
    for i, at, *_ in before.links:
        if i != before.text: spots[i] |= set(range(at, at + 8))
    for i, (x, y) in enumerate(zip(before.sections, after.sections)):
        if i == before.text or x[0] == "__LD,__compact_unwind": continue
        if x[0] != y[0] or x[1] != y[1] or len(x[2]) != len(y[2]): out.append(f"section {x[0]} differs")
        elif x[2] != y[2] and any(n not in spots[i] for n in range(len(x[2])) if x[2][n] != y[2][n]): out.append(f"the bytes of section {x[0]} differ")
    if before.links != after.links: out.append(f"pointers in the data differ: {[z for z in zip(before.links, after.links) if z[0] != z[1]][:2]}")
    return out


def main():
    words, times = sys.argv[1:], 0
    if "--plant" in words:
        at = words.index("--plant")
        times = int(words[at + 1])
        del words[at:at + 2]
    if len(words) < 2: sys.exit(USAGE)
    before, after = Image(words[0]), Image(words[1])
    problems = compare(before, after)
    check = Check(before, after)
    found = check.run(set(words[2:]) or None)
    for problem in problems: print(problem)
    for n, (kind, text, (pa, pb)) in sorted(found.items()):
        print(f"{before.names[n]}: {kind} at {pa:x} and {pb:x}: {text}")
    for (key, which, loc), (whys, _) in check.refused.items():
        for n, (pa, _), *shown in whys: print(f"{before.names[n]}: {name_of(loc)} at {pa:x} differs for {'a function called' if which == 'need' else 'the caller'} through a pointer ({key}): {' and '.join(shown)}")
    found = {*found, *(n for whys, _ in check.refused.values() for n, *_ in whys)}
    if check.alike_words: print("shown by equal words alone:", ", ".join(before.names[n] for n in sorted(check.alike_words)))
    print(f"{len(before.places)} functions, {len(before.code):,} and {len(after.code):,} bytes: {len(found)} not shown to do the same, {time.time() - START:.0f} s", flush=True)
    if problems or found: sys.exit(1)
    if times:
        sys.dont_write_bytecode = True
        import planted_mistakes
        seen, missed = planted_mistakes.plant(check, times)
        print(f"{seen} of {seen + missed} planted mistakes found, {time.time() - START:.0f} s")
        sys.exit(bool(missed))


START, JOBS = time.time(), int(os.environ.get("JOBS", 4))
if __name__ == "__main__": main()
