#!/usr/bin/env python3
import bisect, collections, heapq, os, re, struct, sys

USAGE = """usage: tools/settle-elf.py [--fixed] OBJECT [OUTPUT]
Makes an x86-64 ELF object of Dream smaller and puts its hot code together. Equal blocks of a function
become one, equal ends of paths that only fail are kept once for the whole program, branches are as
short as they can be, and functions stand without gaps. The handlers in tools/handler-heat.txt come
first. Few of their jumps cross or end at a multiple of 32 bytes, where many Intel processors decode them
anew each time, and they lie in few cache lines. AMD's processors tell the ways that led to a jump apart by
bits 2 and 3 of the last byte of the jumps before it, by eight of them at least. tools/handler-turns.txt
names the handlers, how often each of their jumps is taken in 1000 instructions, then the ways that go on differently: how many guesses in
1000 instructions are lost if no pair of jumps in the line ends apart. A branch that goes two ways in a
loop is guessed by a longer history: each taken jump moves it by one bit and adds bits 1, 2 ^ 3, 4 ^ 5, 6 ^ 7
and 8 of its last byte. Two ways that leave the same history when either is taken forever are one to the
processor, so no loop in the last part of that file has them, and the code asks
for a multiple of 512 to begin at. Behind the handlers
follow the functions a small text runs through once from parsing to its first call, those in
tools/compile-functions.txt, then all others; jumps of short loops are kept off these places too.
The modules and functions in tools/rare.txt also share the ends of paths that succeed, and runs of
instructions outside their loops are called from one place. No other path that succeeds gets an
instruction more.
With --fixed the object is for a program with a fixed address.
The result is read again and walked beside the object it came from: every path has to run the same
instructions. Whatever is not understood ends the script and leaves the object as it is.
Prints what it did; without OUTPUT nothing is written."""

ABS64, PC32, PLT32, ABS32, SLOT, PC64 = 1, 2, 4, 10, 22, 24
PLAIN, BRANCH, JUMP, CALL, RET, TRAP, AWAY, PLACE = range(8)
FAILS, WRITES, FIXED_NAME = b"\xf9", 1, b".rodata.wide"
LINE, WINDOW, LONG = 64, 32, 512
CROSS, PAD, TURN, CHOICES = 0.5, 0.06, 0.02, 30
LEAST = 8
LOOP_PAD, LOOP_TURN, LOOP_CHOICES = 0.05, 0.0003, 400
NUMBERED = re.compile(r"#\d+")
LOST, HEAVY, TORN, FIRST, ENTER, BREAK = 2.0, 1.5, 16, 15, 1.0, 1.0
UNSEEN, REACH = 60.0, 512
WAITS = 20, 12, 28, 36
HEAT, TOGETHER, RARE, WAYS = (os.path.join(os.path.dirname(os.path.abspath(__file__)), name) for name in ("handler-heat.txt", "compile-functions.txt", "rare.txt", "handler-turns.txt"))


class Odd(Exception): pass


def spread(*ranges): return frozenset(b for r in ranges for b in (r if isinstance(r, (range, tuple)) else (r,)))


ALU = [b for b in range(0x40)]
MODRM = spread(*[b for b in ALU if b & 7 < 4], 0x63, range(0x84, 0x8C), 0x8D, 0x8F, range(0xD0, 0xD4))
MODRM_BYTE = spread(0x6B, 0x80, 0x83, 0xC0, 0xC1, 0xC6)
MODRM_WORD = spread(0x69, 0x81, 0xC7)
BARE = spread(range(0x50, 0x60), 0x90, 0x99, 0xA4, 0xA5, 0xAA, 0xAB, 0xF5, 0xF8, 0xF9)
IMM_BYTE = spread(*[b for b in ALU if b & 7 == 4], 0x6A, 0xA8, range(0xB0, 0xB8))
IMM_WORD = spread(*[b for b in ALU if b & 7 == 5], 0x68, 0xA9)
TWO_BARE = spread(0x05, 0x31, 0xA2, range(0xC8, 0xD0))
TWO_MODRM = spread(0x01, 0x0D, range(0x10, 0x19), 0x1F, range(0x28, 0x30), range(0x40, 0x70), range(0x74, 0x77), range(0x7C, 0x80), range(0x90, 0xA0), 0xA3, 0xA5, 0xAB, 0xAD, 0xAE, 0xAF, 0xB0, 0xB1, 0xB3, range(0xB6, 0xB9), range(0xBB, 0xC2), 0xC3, 0xC7, range(0xD0, 0xFF))
TWO_BYTE = spread(range(0x70, 0x74), 0xA4, 0xAC, 0xBA, 0xC2, 0xC4, 0xC5, 0xC6)
VEX_BYTE = spread(0x70, 0x71, 0x72, 0x73, 0xC2, 0xC4, 0xC5, 0xC6)


def modrm(code, at):
    b = code[at]
    mode, low = b >> 6, b & 7
    if mode == 3: return at + 1, None
    at += 1
    if low == 4:
        base = code[at] & 7
        at += 1
        if mode == 0: return (at + 4 if base == 5 else at), None
    elif low == 5 and mode == 0: return at + 4, at
    return at + (1 if mode == 1 else 4 if mode == 2 else 0), None


def read(code, start):
    at, wide, repeats, lock = start, False, False, False
    b = code[at]
    while b in (0x66, 0xF2, 0xF3, 0xF0, 0x64, 0x65):
        wide, repeats, lock = wide or b == 0x66, repeats or b in (0xF2, 0xF3), lock or b == 0xF0
        at += 1
        b = code[at]
    plain = at == start
    if b in (0xC4, 0xC5, 0x62):
        if not plain: raise Odd("prefix before a vector instruction")
        if b == 0xC5: space, op, at = 1, code[at + 2], at + 3
        elif b == 0xC4: space, op, at = code[at + 1] & 31, code[at + 3], at + 4
        else: space, op, at = code[at + 1] & 7, code[at + 4], at + 5
        if not 1 <= space <= 3: raise Odd("vector instruction")
        if space == 1 and op == 0x77 and b != 0x62: return at, PLAIN, None
        end, rip = modrm(code, at)
        return end + (space == 3 or space == 1 and op in VEX_BYTE), PLAIN, rip
    rex = 0
    if b & 0xF0 == 0x40:
        rex = b
        at += 1
        b = code[at]
    at += 1
    size = 2 if wide and not rex & 8 else 4
    if b in MODRM:
        end, rip = modrm(code, at)
        return end, PLAIN, rip
    if b in MODRM_BYTE:
        end, rip = modrm(code, at)
        return end + 1, PLAIN, rip
    if b in MODRM_WORD:
        end, rip = modrm(code, at)
        return end + size, PLAIN, rip
    if b in BARE: return at, PLAIN, None
    if b in IMM_BYTE: return at + 1, PLAIN, None
    if b in IMM_WORD: return at + size, PLAIN, None
    if 0xB8 <= b < 0xC0: return at + (8 if rex & 8 else size), PLAIN, None
    if b in (0xF6, 0xF7):
        end, rip = modrm(code, at)
        if code[at] >> 3 & 7 == 1: raise Odd("unknown instruction")
        return end + ((1 if b == 0xF6 else size) if code[at] >> 3 & 7 == 0 else 0), PLAIN, rip
    if b in (0xFE, 0xFF):
        how = code[at] >> 3 & 7
        end, rip = modrm(code, at)
        if how < 2 or b == 0xFF and how in (2, 6): return end, PLAIN, rip
        if b == 0xFF and how == 4: return end, AWAY, rip
        raise Odd("unknown instruction")
    if b == 0x0F:
        b = code[at]
        at += 1
        if 0x80 <= b < 0x90 and plain and not rex: return at + 4, BRANCH, at
        if b == 0x0B and plain: return at, TRAP, None
        if b == 0x01 and code[at] == 0xF9: return at + 1, PLAIN, None
        if b in TWO_BARE: return at, PLAIN, None
        if b in (0x38, 0x3A):
            end, rip = modrm(code, at + 1)
            return end + (b == 0x3A), PLAIN, rip
        if b in TWO_MODRM or b in (0xBC, 0xBD):
            end, rip = modrm(code, at)
            return end, PLAIN, rip
        if b in TWO_BYTE:
            end, rip = modrm(code, at)
            return end + 1, PLAIN, rip
        raise Odd("unknown instruction")
    if plain and not rex:
        if 0x70 <= b < 0x80: return at + 1, BRANCH, at
        if b == 0xEB: return at + 1, JUMP, at
        if b == 0xE9: return at + 4, JUMP, at
        if b == 0xE8: return at + 4, CALL, at
        if b == 0xC3: return at, RET, None
        if b == 0xCC: return at, TRAP, None
    raise Odd("unknown instruction")


def number(code, at, size): return int.from_bytes(code[at:at + size], "little", signed=True)


class Item:
    __slots__ = "text", "kind", "aim", "tie", "old", "seat", "long", "key"

    def __init__(self, text, kind, aim, tie, old):
        self.text, self.kind, self.aim, self.tie, self.old, self.seat, self.long = text, kind, aim, tie, old, None, False
        self.key = text, kind, tie

    def size(self):
        if self.kind == BRANCH: return 6 if self.long else 2
        if self.kind == JUMP: return 5 if self.long else 2
        return len(self.text)

    def ends(self): return self.kind in ENDS


ENDS = frozenset((JUMP, RET, TRAP, AWAY))


def loads_address(text):
    if len(text) == 5 and text[0] & 0xF8 == 0xB8: return text[0] & 7
    if len(text) == 6 and text[0] == 0x41 and text[1] & 0xF8 == 0xB8: return 8 | text[1] & 7
    return None


def of_stack(text):
    at = rex = vector = 0
    while text[at] in (0x66, 0xF2, 0xF3, 0xF0, 0x64, 0x65): at += 1
    if text[at] in (0xC4, 0xC5, 0x62):
        vector, at = True, at + {0xC5: 2, 0xC4: 3, 0x62: 4}[text[at]]
        if text[at] == 0x77 and len(text) == at + 1: return False, 0
    elif text[at] & 0xF0 == 0x40: rex, at = text[at], at + 1
    b, at = text[at], at + 1
    if not vector:
        if b in range(0x50, 0x60) or b in (0x68, 0x6A) or b == 0xFF and text[at] >> 3 & 7 in (2, 3, 6) or b == 0x8F: return True, 0
        if b & 0xF8 == 0xB8: return b & 7 == 4 and not rex & 1, 0
        if b == 0x0F:
            b, at = text[at], at + 1
            if b in (0x38, 0x3A): vector, at = True, at + 1
            elif b not in TWO_MODRM and b not in TWO_BYTE and b not in (0xBC, 0xBD): return b not in TWO_BARE and b != 0x01, 0
            else: vector = b not in range(0x40, 0x50) and b not in range(0xA0, 0xC2) and b != 0xC7
        elif b not in MODRM and b not in MODRM_BYTE and b not in MODRM_WORD and b not in (0xF6, 0xF7, 0xFE, 0xFF): return False, 0
    m = text[at]
    own = not vector and m >> 3 & 7 == 4 and not rex & 4
    if m >> 6 == 3: return own or not vector and m & 7 == 4 and not rex & 1, 0
    if m & 7 != 4 or text[at + 1] & 7 != 4 or rex & 1: return own, 0
    return True, int.from_bytes(text[at + 2:at + (3 if m >> 6 == 1 else 6)], "little", signed=True) if m >> 6 else 0


def under_stack(item): return item.kind in (PLAIN, PLACE) and of_stack(item.text)[1] < 0


def leads_to(text):
    if len(text) == 7 and text[0] & 0xFB == 0x48 and text[1] == 0x8D and text[2] & 0xC7 == 5: return (text[0] & 4) << 1 | text[2] >> 3 & 7
    return None


def read_item(code, at, end, ties, traps):
    stop, kind, field = read(code, at)
    if stop > end: raise Odd("an instruction leaves its function")
    if kind == BRANCH:
        near = code[at] != 0x0F
        condition = code[at if near else at + 1] & 15
        return stop, Item(bytes((condition,)), BRANCH, stop + number(code, field, 1 if near else 4), (), at)
    if kind == TRAP: return stop, Item(code[at:stop], TRAP, None, traps.get(at, ()), at)
    if field is None:
        if stop - 4 in ties: field = stop - 4
        else:
            field = next((p for p in range(at + 1, stop - 4) if p in ties), None) if len(ties) > 0 and stop - at > 5 else None
            if field is None: return stop, Item(code[at:stop], kind, None, (), at)
        tie, text = ties[field], code[at:field] + bytes(4) + code[field + 4:stop]
        if tie[1] is None: return stop, Item(text, PLACE, tie[2], (field - at, ABS32), at)
        if tie[0] != ABS32: raise Odd("a relocation of a number")
        return stop, Item(text, kind, None, (field - at,) + tie, at)
    tie = ties.get(field)
    if kind in (JUMP, CALL) and tie is None:
        aim = stop + number(code, field, stop - field)
        if kind == CALL and at in traps: return stop, Item(b"\xe8" + aim.to_bytes(4, "little"), TRAP, None, traps[at], at)
        return stop, Item(b"\xe8\0\0\0\0" if kind == CALL else b"", kind, aim, (), at)
    if tie is not None:
        return stop, Item(code[at:field] + bytes(4) + code[field + 4:stop], kind, None, (field - at,) + tie, at)
    return stop, Item(code[at:field] + bytes(4) + code[field + 4:stop], PLACE, stop + number(code, field, 4), (field - at,), at)


class Function:
    def __init__(self, start, items):
        self.start, self.items, self.became, self.known = start, items, {}, {i.old for i in items}
        self.landings = {i.aim for i in items if i.kind == PLACE and i.aim in self.known and i.aim != start}
        self.held, self.rare = frozenset(), False

    def label(self, a):
        while a in self.became: a = self.became[a]
        return a

    def inside(self, item): return item.kind in (BRANCH, JUMP) and item.aim in self.known or item.kind == PLACE and item.aim in self.landings

    def aim_of(self, item): return self.label(item.aim) if self.inside(item) else item.aim

    def key(self, item): return item.key, self.aim_of(item)

    def used(self): return {self.aim_of(i) for i in self.items if self.inside(i)} | {self.label(self.start)} | {self.label(a) for a in self.held}

    def sweep(self):
        while True:
            used, kept, falls, again = self.used(), [], True, False
            for item in self.items:
                if falls or item.old in used:
                    falls = item.kind not in ENDS
                    kept.append(item)
                else: again = True
            self.items = out = []
            for i, item in enumerate(kept):
                after = kept[i + 1].old if i + 1 < len(kept) else None
                if item.kind == JUMP and self.inside(item):
                    goal = self.aim_of(item)
                    if goal != item.old and item.old != self.label(self.start):
                        if item.old not in self.became: self.became[item.old], again = goal, True
                        if after == goal:
                            again = True
                            continue
                if item.kind == JUMP and out and out[-1].kind == BRANCH and self.inside(out[-1]) and self.aim_of(out[-1]) == after and item.old not in used and item.tie == ():
                    before = out.pop()
                    item, again = Item(bytes((before.text[0] ^ 1,)), BRANCH, item.aim, (), before.old), True
                out.append(item)
            if not again: return

    def cold(self):
        items, index = self.items, {item.old: i for i, item in enumerate(self.items)}
        used, state, changed = self.used(), [False] * len(self.items), True
        goals = [index.get(self.aim_of(i)) if i.kind in (BRANCH, JUMP) else None for i in items]
        while changed:
            changed = False
            for i in range(len(items) - 1, -1, -1):
                if state[i]: continue
                kind = items[i].kind
                if kind == RET: now = i > 0 and items[i - 1].text == FAILS and items[i].old not in used
                elif kind == TRAP: now = True
                elif kind == AWAY: now = False
                elif kind == JUMP: now = goals[i] is not None and state[goals[i]]
                else: now = i + 1 < len(items) and state[i + 1] and (kind != BRANCH or goals[i] is not None and state[goals[i]])
                if now: state[i] = changed = True
        return state

    def once(self):
        n, index = len(self.items), {item.old: i for i, item in enumerate(self.items)}
        if not self.rare: return [False] * n
        rows = [index[self.label(a)] for a in self.landings | self.held if self.label(a) in index]
        goals = [([index[self.aim_of(item)]] if item.kind in (BRANCH, JUMP) and self.inside(item) else []) + ([i + 1] if item.kind not in ENDS and i + 1 < n else []) + (rows if item.kind == AWAY else []) for i, item in enumerate(self.items)]
        seen, low, held, out, stack, count = [0] * n, [0] * n, [False] * n, [True] * n, [], 0
        for root in range(n):
            work = [] if seen[root] else [(root, 0)]
            while work:
                i, k = work.pop()
                if k: low[i] = min(low[i], low[goals[i][k - 1]])
                else:
                    count += 1
                    seen[i], held[i] = count, True
                    low[i] = count
                    stack.append(i)
                while k < len(goals[i]):
                    to, k = goals[i][k], k + 1
                    if not seen[to]:
                        work += (i, k), (to, 0)
                        break
                    if held[to]: low[i] = min(low[i], seen[to])
                else:
                    if low[i] != seen[i]: continue
                    ring = stack[stack.index(i):]
                    del stack[-len(ring):]
                    for j in ring: held[j], out[j] = False, len(ring) == 1 and j not in goals[j]
        return out

    def merge(self):
        while True:
            items, state, groups = self.items, [a or b for a, b in zip(self.cold(), self.once())], collections.defaultdict(list)
            keys = [self.key(item) for item in items]
            for i, item in enumerate(items):
                if item.kind in ENDS and item.kind != AWAY: groups[keys[i], keys[i - 1] if i else None].append(i)
            gone, replaced = set(), {}
            for ends in groups.values():
                for j in range(1, len(ends)):
                    best, b = (0, None), ends[j]
                    for k in range(max(0, j - 40), j):
                        a, n = ends[k], 0
                        if a in gone: continue
                        while b - n > a and a - n >= 0 and keys[a - n] == keys[b - n] and a - n not in gone and b - n not in gone and a - n not in replaced and b - n not in replaced:
                            if n and items[a - n].kind in ENDS: break
                            n += 1
                        if n > best[0]: best = n, a
                    n, a = best
                    while n > 0:
                        first = b - n + 1
                        enters = first == 0 or items[first - 1].kind not in ENDS
                        if not enters or first > 0 and state[first] and sum(i.size() for i in items[first:b + 1]) > 5: break
                        n -= 1
                    if n < 1: continue
                    first = b - n + 1
                    for i in range(first, b + 1):
                        self.became[items[i].old] = items[a - (b - i)].old
                        gone.add(i)
                    if items[first - 1].kind not in ENDS: replaced[first] = items[a - n + 1].old
            if not gone: return
            self.items = out = []
            for i, item in enumerate(items):
                if i in replaced:
                    old = "jump", item.old
                    self.known.add(old)
                    out.append(Item(b"", JUMP, replaced[i], (), old))
                elif i not in gone: out.append(item)
            self.sweep()

    def tails(self):
        state = self.cold()
        for i, item in enumerate(self.items):
            if item.kind != RET and not (self.rare and (item.kind == AWAY or item.kind == JUMP and not self.inside(item))) or not (state[i] or self.rare): continue
            first = i
            while first > 0 and (state[first - 1] or self.rare) and self.items[first - 1].kind in (PLAIN, CALL, PLACE) and not self.inside(self.items[first - 1]): first -= 1
            yield first, i

    def share(self, choose):
        out, last = [], 0
        for first, i in list(self.tails()):
            found = choose(self.items[first:i + 1])
            if found is None: continue
            home, n = found
            first = i + 1 - n
            out += self.items[last:first]
            labels = self.items[first:i + 1]
            old = "jump", labels[0].old
            self.known.add(old)
            self.became[labels[0].old] = old
            out.append(Item(b"", JUMP, ("home", home, 0), (), old))
            used = self.used()
            for j, item in enumerate(labels[1:], 1):
                if item.old not in used: continue
                old = "jump", item.old
                self.known.add(old)
                self.became[item.old] = old
                out.append(Item(b"", JUMP, ("home", home, j), (), old))
            last = i + 1
        self.items = out + self.items[last:]

    def movable(self):
        used, state, near = self.used(), [a or b for a, b in zip(self.cold(), self.once())], any(under_stack(item) for item in self.items)
        for i, item in enumerate(self.items):
            if i == 0 or item.old in used: yield None
            if near or not state[i] or self.inside(item) or item.kind not in (PLAIN, PLACE, CALL): yield None
            else: yield item, (item.key, item.aim), item.kind == CALL, item.kind != CALL and of_stack(item.text)[0]

    def part(self, instead):
        out = []
        for item in self.items:
            aim = instead.get(item.old, 0)
            if aim == 0: out.append(item)
            elif aim is not None:
                old = "part", item.old
                self.known.add(old)
                self.became[item.old] = old
                out.append(Item(b"\xe8\0\0\0\0", CALL, aim, (), old))
        self.items = out

    def direct(self):
        counts, falls = collections.Counter(), {self.label(self.start)} | {self.label(a) for a in self.landings}
        for i, item in enumerate(self.items):
            if self.inside(item): counts[self.aim_of(item)] += 1
            if item.kind not in ENDS and i + 1 < len(self.items): falls.add(self.items[i + 1].old)
        alone = {i.old: i for i in self.items if i.kind == JUMP and i.tie == () and not self.inside(i) and counts[i.old] == 1 and i.old not in falls}
        gone = set()
        for item in self.items:
            goal = self.aim_of(item) if self.inside(item) else None
            if goal in alone:
                gone.add(goal)
                item.aim = alone[goal].aim
        self.items = [i for i in self.items if i.old not in gone]

    def settle(self):
        items, index = self.items, {item.old: item for item in self.items}
        branches = [(i, index[self.aim_of(i)] if self.inside(i) else None) for i in items if i.kind in (BRANCH, JUMP) and i.tie == ()]
        for item, goal in branches: item.long = goal is None
        while True:
            at = 0
            for item in items:
                item.seat = at
                at += item.size()
            grown = False
            for item, goal in branches:
                if not item.long and not -128 <= goal.seat - item.seat - 2 <= 127: item.long = grown = True
            if not grown: break
        self.size, self.seats = at, index


class Tails:
    def __init__(self):
        self.ids, self.parts, self.counts = {}, [None], collections.Counter()

    def path(self, items):
        at, out = 0, []
        for item in reversed(items):
            key = item.key, item.aim, at
            if key not in self.ids:
                self.ids[key] = len(self.parts)
                self.parts.append((item, at, (self.parts[at][2] if at else 0) + item.size(), (self.parts[at][3] if at else 0) + 1))
            at = self.ids[key]
            out.append(at)
        return out

    def count(self, items):
        for at in self.path(items): self.counts[at] += 1

    def choose(self):
        self.taken = {}
        for at in range(1, len(self.parts)):
            n, (_, below, size, _) = self.counts[at], self.parts[at]
            known = self.taken.get(below) if below else None
            base = self.parts[known][2] if known else 0
            won = (n - 1) * (size - base) - (5 if known else 5 * n)
            self.taken[at] = at if n > 1 and won > 0 else known
        self.wanted = set()

    def find(self, items):
        at = self.taken[self.path(items)[-1]]
        if at is None: return None
        self.wanted.add(at)
        return at, self.parts[at][3]

    def homes(self):
        above, need, todo = collections.defaultdict(list), set(), list(self.wanted)
        while todo:
            at = todo.pop()
            if at in need: continue
            need.add(at)
            below = self.taken[self.parts[at][1]] if self.parts[at][1] else None
            above[below].append(at)
            if below: todo.append(below)
        items, seats = [], {}

        def put(at, below):
            children = sorted(above[at], key=lambda c: (-self.counts[c], c))
            for child in children[1:]: put_alone(child, at)
            if children: put(children[0], at)
            lay(at, below)

        def lay(at, below):
            step, j = at, 0
            while step != (below or 0):
                part = self.parts[step]
                seats[at, j] = seats[step, 0] = "home", step, 0
                items.append(Item(part[0].text, part[0].kind, part[0].aim, part[0].tie, seats[at, j]))
                step, j = part[1], j + 1
            while step:
                seats[at, j] = "home", step, 0
                step, j = self.parts[step][1], j + 1

        def put_alone(at, below):
            put(at, below)
            items.append(Item(b"", JUMP, ("home", below, 0), (), ("jump", at)))

        for root in sorted(above[None], key=lambda c: (-self.counts[c], c)): put(root, None)
        return items, seats


def parts(functions):
    line, ids = [], {}
    for f in functions:
        line += f.movable()
        line.append(None)
    keys = [-1 if one is None or one[3] else ids.setdefault(one[1], len(ids)) for one in line]
    groups, n, found = collections.defaultdict(list), 1, []
    for i, key in enumerate(keys):
        if key >= 0: groups[key].append(i)
    while groups:
        n += 1
        longer = collections.defaultdict(list)
        for k, places in enumerate(groups.values()):
            if len(places) < 2 or line[places[0] + n - 2][2]: continue
            for i in places:
                if keys[i + n - 1] >= 0: longer[k, keys[i + n - 1]].append(i)
        groups = {k: places for k, places in longer.items() if len(places) > 1}
        for places in groups.values():
            found.append((places, n, sum(line[places[0] + j][0].size() for j in range(n)), not line[places[0] + n - 1][2]))
    won = lambda k, count: count * (found[k][2] - 5) - found[k][2] - found[k][3]
    heap = [(-won(k, len(places)), k) for k, (places, *_) in enumerate(found) if won(k, len(places)) > LEAST]
    heapq.heapify(heap)
    taken, instead, items, count = bytearray(len(line)), {}, [], 0
    while heap:
        hoped, k = heapq.heappop(heap)
        places, n, _, returns = found[k]
        free, end = [], 0
        for i in places:
            if i >= end and not any(taken[i:i + n]):
                free.append(i)
                end = i + n
        real = won(k, len(free))
        if real <= LEAST: continue
        if real < -hoped:
            heapq.heappush(heap, (-real, k))
            continue
        for i in free:
            taken[i:i + n] = b"\1" * n
            for j in range(n): instead[line[i + j][0].old] = None if j else ("part", count, 0)
        for j in range(n):
            item = line[free[0] + j][0]
            last = item.kind == CALL
            items.append(Item(b"\xe9" + item.text[1:] if last and item.tie else b"" if last else item.text, JUMP if last else item.kind, item.aim, item.tie, ("part", count, j)))
            if last and item.tie: items[-1].long = True
        if returns: items.append(Item(b"\xc3", RET, None, (), ("part", count, n)))
        count += 1
    for f in functions: f.part(instead)
    return items, count


class Object:
    def __init__(self, data):
        self.data = data
        if data[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<2H", data, 16) != (1, 62): raise Odd("not an x86-64 ELF object")
        at, = struct.unpack_from("<Q", data, 40)
        n, names = struct.unpack_from("<2H", data, 60)
        self.sections = [list(struct.unpack_from("<2I4Q2I2Q", data, at + 64 * i)) for i in range(n)]
        self.bodies = [b"" if s[1] in (0, 8) else data[s[4]:s[4] + s[5]] for s in self.sections]
        self.name_table = names
        text_of = lambda table, a: self.bodies[table][a:self.bodies[table].index(0, a)].decode()
        self.names = [text_of(names, s[0]) for s in self.sections]
        if len(set(self.names)) != n or any(x not in self.names for x in (".text", ".rodata", ".symtab", ".rela.text")): raise Odd("sections")
        if any(x.startswith((".eh_frame", ".gcc_except", ".debug", ".group", ".stack_sizes")) for x in self.names): raise Odd("tables about the code")
        self.text, self.readonly, self.table = (self.names.index(x) for x in (".text", ".rodata", ".symtab"))
        if any(s[2] & 4 for i, s in enumerate(self.sections) if i != self.text): raise Odd("code in two sections")
        if any(s[1] not in (0, 1, 2, 3, 4, 8, 14, 15) for s in self.sections): raise Odd("a kind of section")
        self.strings = self.sections[self.table][6]
        self.symbols = [list(s) for s in struct.iter_unpack("<I2BH2Q", self.bodies[self.table])]
        if any(s[3] == self.text and s[1] & 15 not in (2, 3) for s in self.symbols): raise Odd("a symbol of the code")
        self.text_symbol = next(i for i, s in enumerate(self.symbols) if s[1] & 15 == 3 and s[3] == self.text)
        self.relocations = {}
        for i, s in enumerate(self.sections):
            if s[1] == 4: self.relocations[s[7]] = (i, [(at, info & 0xFFFFFFFF, info >> 32, add) for at, info, add in struct.iter_unpack("<2Qq", self.bodies[i])])
        self.starts = {}
        for name, info, _, section, value, size in self.symbols:
            if section != self.text or info & 15 != 2: continue
            if value in self.starts:
                if self.starts[value][0] != size: raise Odd("two sizes of a function")
                if info >> 4: continue
            self.starts[value] = size, text_of(self.strings, name)
        self.order = sorted(self.starts)
        code, last = self.bodies[self.text], 0
        for a in self.order + [len(code)]:
            if a < last or code[last:a].strip(b"\xcc") and code[last:a].strip(b"\0"): raise Odd("code of no function")
            last = a + self.starts[a][0] if a in self.starts else a
        if not self.order or self.order[0] != 0 or self.starts[0][1] not in ("dream_attach", "dream_windows_begin"): raise Odd("the start of the library")

    def name(self, symbol):
        strings = self.bodies[self.strings]
        return strings[symbol[0]:strings.index(0, symbol[0])]

    def in_text(self, symbol, add):
        s = self.symbols[symbol]
        if s[3] != self.text: return None
        return s[4] + add

    def ties(self):
        out = {}
        for at, kind, symbol, add in self.relocations[self.text][1]:
            goal = self.in_text(symbol, add)
            if goal is not None:
                if at < self.starts[0][0] and kind == PC32 and self.symbols[symbol][1] & 15 == 2: continue
                if at < self.starts[0][0] or kind != ABS32 or goal not in self.starts: raise Odd("a relocation to the code in the code")
                symbol, add = None, goal
            if kind not in (PC32, PLT32, ABS32, SLOT) and at >= self.starts[0][0]: raise Odd("a kind of relocation")
            if at in out: raise Odd("two relocations of a place")
            out[at] = kind, symbol, add
        return out

    def trap_table(self):
        places = [(at, symbol, add) for at, kind, symbol, add in self.relocations[self.text][1] if at < self.starts[0][0] and kind in (PC64, PC32) and self.symbols[symbol][3] == self.readonly]
        if len(places) != 2 or any(at >= self.starts[0][0] or self.symbols[s][1] & 15 != 3 for at, s, _ in places): raise Odd("the places of the traps")
        first, names = places[0][2] - places[0][0], places[1][2] - places[1][0]
        data, at, out = self.bodies[self.readonly], first, []

        def varint():
            nonlocal at
            value = bits = 0
            while True:
                b = data[at]
                value |= (b & 127) << bits
                at, bits = at + 1, bits + 7
                if b < 128: return value

        while True:
            start = int.from_bytes(data[at:at + 4], "little")
            at += 4
            if start == 0xFFFFFFFF: break
            if start not in self.starts: raise Odd("traps of no function")
            place, file, line, traps = start, 0, 0, []
            while True:
                word = varint()
                if word == 0: break
                if word & 15 == 0: raise Odd("another end of the traps")
                if word & 15 == 15:
                    file = word >> 4
                    continue
                place += word >> 4
                move = varint()
                line += move >> 1 ^ -(move & 1)
                traps.append((place, (word & 15, file, line, varint())))
            out.append((start, traps))
        if at != names or not 0 <= first <= names <= len(data): raise Odd("the end of the traps")
        for i, (_, rows) in self.relocations.items():
            for where, kind, symbol, add in rows:
                if i == self.readonly and where >= first or self.symbols[symbol][3] == self.readonly and (i != self.text or where >= self.starts[0][0]) and self.symbols[symbol][4] + add + (4 if kind == PC32 else 0) > first: raise Odd("a relocation about the traps")
        return first, names, out


def varint(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def plain_name(name): return re.sub(r"\.link$", "", name).replace(",_", ", ")


def rare_names():
    with open(RARE) as f: return frozenset(f.read().split())


def fuses(text):
    at = 1 if text[0] & 0xF0 == 0x40 else 0
    op = text[at]
    return op < 0x40 and op & 7 < 6 or op in (0x80, 0x81, 0x83, 0x84, 0x85, 0xA8, 0xA9) or op == 0xFF and text[at + 1] >> 3 & 7 < 2


def jumps(f):
    out, before, share = [], None, 1.0
    for item in f.items:
        if item.kind not in (PLAIN, PLACE, TRAP):
            first = before if item.kind == BRANCH and before is not None and before.kind == PLAIN and fuses(before.text) else item
            out.append((first.seat, item.seat + item.size(), share))
        if item.kind == AWAY:
            if share < 1: break
            share /= 2
        before = item
    return out


def read_ways():
    with open(WAYS) as f: names, rows, loops = (part.split("\n") for part in f.read().strip().split("\n\n"))
    taken = {name: [float(often) for often in jumps.split("/")] for jumps, name in (line.split(" ", 1) for line in names)}
    names = list(taken)
    side = lambda text: (names[int(text.partition(".")[0])], int(text.partition(".")[2]))
    way = lambda text: [side(jump) for jump in text.split(" ")]
    return taken, [(float(lost), [tuple(map(side, pair.split("-"))) for pair in pairs]) for lost, *pairs in (row.split(" ") for row in rows)], [(float(lost), way(one), way(two)) for lost, one, two in (row.split(" | ") for row in loops)]


def is_jump(item): return item.kind in (BRANCH, JUMP, CALL, RET, AWAY)


def print_of(last): return last >> 1 & 1 | (last >> 2 & 1 ^ last >> 3 & 1) << 1 | (last >> 4 & 1 ^ last >> 5 & 1) << 2 | (last >> 6 & 1 ^ last >> 7 & 1) << 3 | (last >> 8 & 1) << 4


def unseen(one, two):
    def history(way):
        out = 0
        for jump in way: out = out << 1 ^ jump
        return out
    a, b = history(one), history(two)
    return a ^ a << len(two) == b ^ b << len(one)


def walks(f):
    index = {id(item): i for i, item in enumerate(f.items)}
    came, front, out = {0: None}, [0], []
    for i in front:
        after = [i + 1] if f.items[i].kind not in ENDS else []
        if f.inside(f.items[i]): after.append(index[id(f.seats[f.aim_of(f.items[i])])])
        for j in after:
            if j not in came:
                came[j] = i
                front.append(j)
    for i, item in enumerate(f.items):
        if item.kind != AWAY: continue
        runs, ends, last = [], [], i
        while i in came and i is not None:
            if f.items[i].kind not in (PLAIN, PLACE, TRAP):
                before = f.items[i - 1] if i and came[i] == i - 1 else None
                first = before if f.items[i].kind == BRANCH and before is not None and before.kind == PLAIN and fuses(before.text) else f.items[i]
                ends.append((first.seat, f.items[i].seat + f.items[i].size()))
            if came[i] != i - 1:
                runs.append((f.items[i].seat, f.items[last].seat + f.items[last].size() - 1))
                last = came[i]
            i = came[i]
        out.append((runs, ends))
    return out


class Ways:
    def __init__(self, taken, rows, loops=()):
        self.taken, self.rows, self.of, self.apart, self.known, self.ready = taken, rows, collections.defaultdict(list), {}, set(), {}
        self.loops, self.prints, self.blinded = collections.defaultdict(list), {}, 0.0
        for row in loops:
            for name in {name for way in row[1:] for name, _ in way}: self.loops[name].append(row)
        for i, (_, pairs) in enumerate(rows):
            for name in {name for pair in pairs for name, _ in pair}: self.of[name].append(i)

    def lost(self, name, ends, at):
        costs = self.ready.setdefault(name, {})
        if at % 16 not in costs:
            mine, costs[at % 16] = {(name, i): at + end - 1 >> 2 & 3 for i, end in enumerate(ends)}, 0.0
            for i in self.of[name]:
                if i in self.known: continue
                left = self.rows[i][0]
                for one, two in self.rows[i][1]:
                    a, b = (mine.get(x) if x[0] == name else self.apart.get(x) for x in (one, two))
                    if a is None or b is None: left /= 4
                    elif a != b:
                        left = 0
                        break
                costs[at % 16] += left ** HEAVY
        return costs[at % 16]

    def closing(self, name): return [row for row in self.loops[name] if all(other == name or (other, i) in self.prints for way in row[1:] for other, i in way)]

    def blind(self, name, rows, jumps, at):
        there = lambda way: [print_of(at + jumps[i] - 1) if other == name and i < len(jumps) else self.prints.get((other, i), 0) for other, i in way]
        return sum(lost for lost, one, two in rows if unseen(there(one), there(two)))

    def put_jumps(self, name, jumps, at):
        for i, end in enumerate(jumps): self.prints[name, i] = print_of(at + end - 1)

    def put(self, name, ends, at):
        for i, end in enumerate(ends): self.apart[name, i] = at + end - 1 >> 2 & 3
        for i in self.of[name]:
            ends_of = [(self.apart.get(a), self.apart.get(b)) for a, b in self.rows[i][1]]
            if any(None not in pair and pair[0] != pair[1] for pair in ends_of): self.known.add(i)
            for pair in self.rows[i][1]:
                for other, _ in pair: self.ready.pop(other, None)

    def alike(self): return [row for i, row in enumerate(self.rows) if i not in self.known]


def torn_at(f, at): return [share for a, b, share in f.jumps if (at + a) // WINDOW != (at + b) // WINDOW]


def placed(left, at, ways, wait):
    out, padding, torn, bad = [], 0, 0, 0.0
    for i, f in enumerate(left):
        f.heat, f.rank, f.jumps, f.aways = FIRST / (FIRST + i), i, jumps(f), [item.seat + item.size() for item in f.items if item.kind == AWAY]
        f.ends = [item.seat + item.size() for item in f.items if is_jump(item)]
        paths = list(zip(walks(f), ways.taken.get(f.name, [])))
        f.entered = [sum(((at + b) // LINE - (at + a) // LINE) * often for (runs, _), often in paths for a, b in runs) for at in range(LINE)]
        f.broken = [sum(often for (_, ends), often in paths for a, b in ends if (at + a) // WINDOW != (at + b) // WINDOW) for at in range(WINDOW)]

    def cost(f, here):
        crossed = (here + f.size - 1) // LINE - here // LINE + 1 - -(-f.size // LINE)
        return crossed * CROSS + f.entered[here % LINE] * ENTER + f.broken[here % WINDOW] * BREAK + sum(torn_at(f, here)) * (1 + TORN * f.heat)

    while left:
        best = float("inf"), 0, 0
        for turn, f in enumerate(left[:1 if len(out) - left[0].rank >= wait else CHOICES]):
            closing = ways.closing(f.name)
            for pad in range(LINE if f.size <= LONG else 16):
                more = pad * PAD + turn * TURN
                if more >= best[0]: break
                best = min(best, (cost(f, at + pad) + ways.lost(f.name, f.aways, at + pad) * LOST + ways.blind(f.name, closing, f.ends, at + pad) * UNSEEN + more, turn, pad))
        _, turn, pad = best
        f = left.pop(turn)
        f.place = at + pad
        ways.blinded += ways.blind(f.name, ways.closing(f.name), f.ends, f.place)
        ways.put(f.name, f.aways, f.place)
        ways.put_jumps(f.name, f.ends, f.place)
        padding, torn, bad, at = padding + pad, torn + len(torn_at(f, f.place)), bad + cost(f, f.place), f.place + f.size
        out.append(f)
    return bad + sum(lost ** HEAVY for lost, _ in ways.alike()) * LOST + ways.blinded * UNSEEN, out, at, padding, torn


def turning(f):
    edge = [item.seat + item.size() for item in f.items]
    rounds = [(f.seats[f.aim_of(item)].seat, end) for item, end in zip(f.items, edge) if item.kind in (BRANCH, JUMP) and f.inside(item) and f.seats[f.aim_of(item)].seat <= item.seat]
    if not rounds: return None
    before, torn = None, [0.0] * WINDOW
    for item, end in zip(f.items, edge):
        if item.kind not in (PLAIN, PLACE, TRAP):
            around = min((b - a for a, b in rounds if a <= item.seat < b), default=0)
            if around:
                first = before if item.kind == BRANCH and before is not None and before.kind == PLAIN and fuses(before.text) else item
                for at in range(WINDOW):
                    if (at + first.seat) // WINDOW != (at + end) // WINDOW: torn[at] += LINE / max(LINE, around)
        before = item
    return torn


def fitted(left, at):
    out, padding = [], 0
    torn = {f: turning(f) for f in left}

    def cost(turn, pad): return (torn[left[turn]][(at + pad) % WINDOW] if torn[left[turn]] else 0) + pad * LOOP_PAD + turn * LOOP_TURN, turn, pad

    while left:
        _, turn, pad = min(cost(turn, pad) for turn, f in enumerate(left[:LOOP_CHOICES]) for pad in range(WINDOW if torn[f] else 1))
        f = left.pop(turn)
        f.place = at + pad
        padding, at = padding + pad, f.place + f.size
        out.append(f)
    return out, at, padding


def settle(obj, fixed):
    code, ties, stats = obj.bodies[obj.text], obj.ties(), collections.OrderedDict()
    first, names, trap_rows = obj.trap_table()
    traps = {at: ("trap",) + what for _, rows in trap_rows for at, what in rows}
    head, functions, reached, rare = obj.starts[0][0], [], set(), rare_names()
    doors = {obj.in_text(s, add) for i, (_, rows) in obj.relocations.items() if i != obj.text for _, _, s, add in rows} - {None} - obj.starts.keys()
    for start in obj.order[1:]:
        end, at, items = start + obj.starts[start][0], start, []
        while at < end:
            try: at, item = read_item(code, at, end, ties, traps)
            except (Odd, IndexError) as why: raise Odd(f"{why} at {at:#x} in {obj.starts[start][1]}: {code[at:at + 12].hex()}")
            items.append(item)
        if items[-1].kind not in ENDS: raise Odd(f"{obj.starts[start][1]} does not end")
        f = Function(start, items)
        f.name = plain_name(obj.starts[start][1])
        f.rare = f.name in rare or obj.starts[start][1].partition(".")[0] in rare
        for item in items:
            if item.aim is None or item.aim in obj.starts or item.kind != CALL and item.aim in f.known: continue
            if item.kind not in (BRANCH, JUMP) or item.aim < head: raise Odd(f"{obj.starts[start][1]} reaches into a function")
            reached.add(item.aim)
        functions.append(f)
    doors |= reached
    for f in functions:
        f.held = frozenset(a for a in doors if f.start < a < f.start + obj.starts[f.start][0])
        f.landings |= f.held
        if not f.held <= f.known: raise Odd(f"an address inside an instruction of {obj.starts[f.start][1]}")
    ends = {at + n for f in functions for i in f.items if i.tie and i.kind != TRAP for at, n in ((i.old, i.tie[0]),)}
    if any(at >= head and at not in ends for at in ties): raise Odd("a relocation of no field")
    if traps.keys() - {i.old for f in functions for i in f.items if i.kind == TRAP}: raise Odd("a trap of no instruction")
    if fixed:
        for f in functions:
            for item in f.items:
                register = leads_to(item.text)
                if register is None or item.kind not in (PLAIN, PLACE) or item.tie[1:2] == (PLT32,): continue
                item.text = (b"\x41" if register > 7 else b"") + bytes((0xB8 | register & 7,)) + bytes(4)
                field = len(item.text) - 4
                item.tie = (field, ABS32, item.tie[2], item.tie[3] + 4) if item.kind == PLAIN else (field, ABS32)
                item.key = item.text, item.kind, item.tie
    for f in functions:
        f.sweep()
        f.merge()
    tails = Tails()
    for f in functions:
        for i, j in f.tails(): tails.count(f.items[i:j + 1])
    tails.choose()
    for f in functions:
        f.share(tails.find)
        f.sweep()
        f.merge()
    items, homes = tails.homes()
    pieces, count = parts(functions)
    stats["parts"] = count
    shared = Function(None, items + pieces)
    shared.label = lambda a: a
    for f in functions:
        for item in f.items:
            if isinstance(item.aim, tuple) and item.aim[0] == "home": item.aim = homes[item.aim[1:]]
        f.direct()
        f.sweep()
    with open(HEAT) as f: heat = f.read().split("\n\n")[0].split("\n")
    known = {plain_name(obj.starts[f.start][1]): f for f in functions}
    heat = [name for name in heat if not NUMBERED.search(name)]
    hot = [known[name] for name in heat if name in known]
    chosen = {f.start for f in hot}
    with open(TOGETHER) as f: names_together = f.read().splitlines()
    near = [known[name] for name in names_together if name in known and known[name].start not in chosen]
    chosen |= {f.start for f in near}
    rest = [shared] + [f for f in functions if f.start not in chosen]
    for f in hot + near + rest: f.settle()
    (taken, rows, loops), tries = read_ways(), []
    for wait in WAITS:
        ways = Ways(taken, rows, loops)
        out = placed(list(hot), head, ways, wait)
        tries.append((out[0], wait, ways, out[1:], [f.place for f in out[1]]))
    _, _, ways, (hot, at, padding, torn), places = min(tries, key=lambda one: one[:2])
    for f, place in zip(hot, places): f.place = place
    near, at, between = fitted(near, at)
    rest, size, more = fitted(rest, at)
    order = hot + near + rest
    if size > len(code): raise Odd("nothing to win")
    if size >= 1 << 30: raise Odd("too large")
    places = {f.start: f.place for f in functions}
    for f in functions:
        for a in f.held: places[a] = f.place + f.seats[f.label(a)].seat
    if doors - places.keys(): raise Odd("an address of no function")
    places[0] = 0
    body, rows, kept_traps = bytearray(b"\xcc" * size), [r for r in obj.relocations[obj.text][1] if r[0] < head], {}
    body[:head] = code[:head]
    for f in order:
        for item in f.items:
            seat, kind = f.place + item.seat, item.kind
            if kind in (BRANCH, JUMP) and item.tie == ():
                if f.inside(item): goal = f.place + f.seats[f.aim_of(item)].seat
                elif isinstance(item.aim, tuple): goal = shared.place + shared.seats[item.aim].seat
                else: goal = places[item.aim]
                distance = goal - seat - item.size()
                if kind == BRANCH: text = b"\x0f" + bytes((0x80 | item.text[0],)) + distance.to_bytes(4, "little", signed=True) if item.long else bytes((0x70 | item.text[0],)) + distance.to_bytes(1, "little", signed=True)
                else: text = b"\xe9" + distance.to_bytes(4, "little", signed=True) if item.long else b"\xeb" + distance.to_bytes(1, "little", signed=True)
            elif item.aim is not None:
                field, goal = item.tie[0] if item.tie else 1, f.place + f.seats[f.aim_of(item)].seat if f.inside(item) else shared.place + shared.seats[item.aim].seat if isinstance(item.aim, tuple) else places[item.aim]
                if len(item.tie) == 2:
                    rows.append((seat + field, ABS32, obj.text_symbol, goal))
                    text = item.text
                else: text = item.text[:field] + (goal - seat - len(item.text)).to_bytes(4, "little", signed=True) + item.text[field + 4:]
            else:
                text = item.text
                if kind == TRAP:
                    if item.tie: kept_traps.setdefault(f, []).append((seat, item.tie[1:]))
                    if text[0] == 0xE8: text = b"\xe8" + (int.from_bytes(text[1:], "little") - seat - len(text)).to_bytes(4, "little", signed=True)
                elif item.tie: rows.append((seat + item.tie[0], *item.tie[1:]))
            body[seat:seat + len(text)] = text
    table = bytearray()
    for f in order:
        if f not in kept_traps: continue
        table += struct.pack("<I", f.place)
        place, file, line = f.place, 0, 0
        for seat, (reason, its_file, its_line, column) in kept_traps[f]:
            if its_file != file: table += varint(its_file << 4 | 15)
            move = its_line - line
            table += varint(seat - place << 4 | reason) + varint(move << 1 if move >= 0 else -move * 2 - 1) + varint(column)
            place, file, line = seat, its_file, its_line
        table.append(0)
    table += b"\xff" * 4
    readonly = obj.bodies[obj.readonly]
    win = names - first - len(table)
    readonly = readonly[:first] + bytes(table) + readonly[names:]
    rows = [(a, k, s, add - win) if a < head and k in (PC64, PC32) and obj.symbols[s][3] == obj.readonly and add - a == names else (a, k, s, add) for a, k, s, add in rows]
    stats["handlers"] = f"{len(hot)}/{len(heat)}"
    stats["code"] = f"{len(code)} -> {size}"
    stats["padding"] = padding
    stats["functions together"] = f"{len(near)}/{len(names_together)}"
    stats["padding of loops"] = between + more
    stats["torn jumps"] = torn
    stats["guesses lost"] = f"{sum(lost for lost, _ in ways.alike()):.1f}/{sum(lost for lost, _ in ways.rows):.1f}"
    stats["blind loops"] = f"{ways.blinded:.1f}"
    stats["shared ends"] = f"{shared.size} bytes"
    stats["trap table"] = f"{names - first} -> {len(table)}"
    sizes = {f.start: f.size for f in functions}
    return bytes(body), rows, readonly, places, sizes, (shared.place, shared.size), stats


def write(obj, result, fixed):
    body, rows, readonly, places, sizes, shared, _ = result
    bodies = list(obj.bodies)
    bodies[obj.text], bodies[obj.readonly] = body, readonly
    local = obj.sections[obj.table][7]
    strings = obj.bodies[obj.strings]
    fresh = [len(strings), 2, 0, obj.text, shared[0], shared[1]] if shared[1] else None
    if fresh: bodies[obj.strings] = strings + b"shared_ends\0"
    symbols = []
    for i, s in enumerate(obj.symbols):
        s = list(s)
        if s[3] == obj.text and s[1] & 15 == 2:
            old = s[4]
            s[4] = places[old]
            s[5] = sizes.get(old, s[5])
        symbols.append(s)
    if fresh: symbols.insert(local, fresh)
    renumber = lambda s: s + 1 if fresh and s >= local else s
    bodies[obj.table] = b"".join(struct.pack("<I2BH2Q", *s) for s in symbols)
    pack = lambda rows: b"".join(struct.pack("<2Qq", at, renumber(s) << 32 | kind, add) for at, kind, s, add in rows)
    for section, (index, old) in obj.relocations.items():
        if section == obj.text:
            bodies[index] = pack(sorted(rows))
            continue
        moved = []
        for at, kind, symbol, add in old:
            goal = obj.in_text(symbol, add)
            if goal is not None:
                if kind != ABS64 or goal not in places: raise Odd("an address inside a function")
                if obj.symbols[symbol][1] & 15 == 3: add = places[goal]
                elif add: raise Odd("an address behind a function")
            moved.append((at, kind, symbol, add))
        bodies[index] = pack(moved)
    out, headers = bytearray(obj.data[:64]), []
    for i, s in enumerate(obj.sections):
        s = list(s)
        if s[1] not in (0, 8):
            out += bytes(-len(out) % max(s[8], 1))
            s[4], s[5] = len(out), len(bodies[i])
            out += bodies[i]
        elif s[1] == 8: s[4] = len(out)
        if i == obj.table and fresh: s[7] += 1
        headers.append(s)
    if fixed and ".data.rel.ro" in obj.names:
        i = obj.names.index(".data.rel.ro")
        if all(obj.symbols[s][3] for _, _, s, _ in obj.relocations.get(i, (0, ()))[1]):
            table, at = headers[obj.name_table], headers[i][0]
            headers[i][2] &= ~WRITES
            out[table[4] + at:table[4] + at + len(FIXED_NAME)] = FIXED_NAME
    headers[obj.text][8] = max(headers[obj.text][8], REACH)
    out += bytes(-len(out) % 8)
    struct.pack_into("<Q", out, 40, len(out))
    for s in headers: out += struct.pack("<2I4Q2I2Q", *s)
    return bytes(out)


def same(old, new):
    a, b = old.bodies[old.text], new.bodies[new.text]
    head = old.starts[0][0]
    if a[:head] != b[:head] or new.starts[0][0] != head: raise Odd("the start of the library changed")
    names = lambda o: {i: (s[1], s[3], s[4] if s[3] != o.text else None, o.name(s)) for i, s in enumerate(o.symbols)}
    names_a, names_b = names(old), names(new)
    ties_a, ties_b = old.ties(), new_ties(new)
    first_a, end_a, rows_a = old.trap_table()
    first_b, end_b, rows_b = new.trap_table()
    if first_a != first_b or old.bodies[old.readonly][end_a:] != new.bodies[new.readonly][end_b:]: raise Odd("the readable data changed")
    if old.bodies[old.readonly][:first_a] != new.bodies[new.readonly][:first_a]: raise Odd("the readable data changed")
    traps_a, traps_b = ({at: t for _, rows in rows_of for at, t in rows} for rows_of in (rows_a, rows_b))
    pairs, todo = {}, []

    def meet(x, y):
        known = pairs.get(x)
        if known is None: pairs[x] = {y}
        elif y in known: return
        else: known.add(y)
        todo.append((x, y))

    by_name = collections.defaultdict(list)
    for s in new.symbols:
        if s[3] == new.text and s[1] & 15 == 2: by_name[new.name(s)].append((s[4], s[1]))
    seen, begins = collections.Counter(), {}
    for s in old.symbols:
        if s[3] != old.text or s[1] & 15 != 2: continue
        name = old.name(s)
        value, info = by_name[name][seen[name]]
        seen[name] += 1
        if info != s[1] or begins.setdefault(s[4], value) != value: raise Odd("a symbol changed")
    for x, y in begins.items():
        if x: meet(x, y)
    for (i, (_, rows)), (j, (_, others)) in zip(old.relocations.items(), new.relocations.items()):
        if i != j: raise Odd("relocations")
        if i == old.text:
            x, y = ([(at, kind, add - at if kind in (PC64, PC32) else add, n[s]) for at, kind, s, add in r if at < head] for r, n in ((rows, names_a), (others, names_b)))
            if len(x) != len(y) or any(p != q and not (p[0] == q[0] and p[1] == q[1] and p[1] in (PC64, PC32) and p[3] == q[3] and (p[2], q[2]) == (end_a, end_b)) for p, q in zip(x, y)): raise Odd("the start of the library changed")
            continue
        if len(rows) != len(others): raise Odd("relocations of data")
        for (at, kind, s, add), (at_b, kind_b, s_b, add_b) in zip(rows, others):
            goal, goal_b = old.in_text(s, add), new.in_text(s_b, add_b)
            if (at, kind) != (at_b, kind_b) or (goal is None) != (goal_b is None): raise Odd("relocations of data")
            if goal is not None and goal not in begins: meet(goal, goal_b)
            elif goal is None and (add, names_a[s]) != (add_b, names_b[s_b]) or goal is not None and begins[goal] != goal_b: raise Odd("relocations of data")
    if len(old.names) != len(new.names): raise Odd("the number of sections")
    for i, name in enumerate(old.names):
        if new.names[i] not in (name, FIXED_NAME.decode() if name == ".data.rel.ro" else name): raise Odd("the names of sections")
        if i not in (old.text, old.readonly, old.table, old.strings, old.name_table) and old.sections[i][1] != 4 and (old.bodies[i] != new.bodies[i] or (old.sections[i][1], old.sections[i][3]) != (new.sections[i][1], new.sections[i][3]) or (old.sections[i][2] ^ new.sections[i][2]) & ~(WRITES if name == ".data.rel.ro" else 0) or old.sections[i][1] == 8 and old.sections[i][5] != new.sections[i][5]): raise Odd(f"{name} changed")
    cache_a, cache_b = {}, {}

    def at(code, cache, ties, traps, place):
        while True:
            found = cache.get(place)
            if found is None:
                stop, item = read_item(code, place, len(code), ties, traps)
                found = cache[place] = stop, item, traps.get(place)
            if found[1].kind != JUMP or found[1].tie: return place, found
            place = found[1].aim

    unsafe = {}

    def lies_under(place):
        k = bisect.bisect_right(old.order, place) - 1
        if k not in unsafe:
            at, end, unsafe[k] = old.order[k], old.order[k] + old.starts[old.order[k]][0], False
            while at < end:
                at, item = read_item(a, at, end, ties_a, traps_a)
                unsafe[k] |= under_stack(item)
        return unsafe[k]

    def through(place, x):
        place, back = place if isinstance(place, tuple) else (place, None)
        while True:
            place, (stop, item, trap) = at(b, cache_b, ties_b, traps_b, place) if back is None else one(place)
            if back is None:
                if item.kind != CALL or item.tie or item.aim in new.starts: return place, (stop, item, trap)
                if lies_under(x): raise Odd("a call writes over what lies under the stack")
                place, back = item.aim, stop
            elif item.kind == RET: place, back = back, None
            elif item.kind == JUMP:
                if not item.tie and item.aim not in new.starts: raise Odd("a part goes astray")
                return place, (back, Item(b"\xe8\0\0\0\0", CALL, item.aim, item.tie, item.old), trap)
            elif item.kind not in (PLAIN, PLACE) or of_stack(item.text)[0]: raise Odd("a part of another kind")
            else: return place, ((stop, back), item, trap)

    def one(place):
        found = cache_b.get(place)
        if found is None:
            stop, item = read_item(b, place, len(b), ties_b, traps_b)
            found = cache_b[place] = stop, item, traps_b.get(place)
        return place, found

    steps = 0
    while todo:
        x, y = todo.pop()
        x, (stop_a, p, trap_a) = at(a, cache_a, ties_a, traps_a, x)
        y, (stop_b, q, trap_b) = through(y, x)
        steps += 1
        kind = p.kind
        if kind == BRANCH and q.kind == BRANCH:
            if p.text == q.text:
                meet(p.aim, q.aim)
                meet(stop_a, stop_b)
            elif p.text[0] ^ q.text[0] == 1:
                meet(p.aim, stop_b)
                meet(stop_a, q.aim)
            else: raise Odd(f"another condition at {x:#x}")
            continue
        fine = p.text == q.text and kind == q.kind and trap_a == trap_b
        if fine and p.tie and kind != TRAP:
            if len(p.tie) != len(q.tie) or p.tie[:2] != q.tie[:2] or len(p.tie) > 2 and (p.tie[1], p.tie[3], names_a[p.tie[2]]) != (q.tie[1], q.tie[3], names_b[q.tie[2]]): fine = False
        register = leads_to(p.text)
        if not fine and register is not None and register == loads_address(q.text) and kind in (PLAIN, PLACE) and q.tie and q.tie[1] == ABS32:
            goal = q.aim if q.kind == PLACE else None
            if kind == PLAIN: fine = p.tie[1] == PC32 and goal is None and (names_a[p.tie[2]], p.tie[3] + 4) == (names_b[q.tie[2]], q.tie[3])
            elif p.aim in begins: fine = begins[p.aim] == goal
            elif goal is not None:
                meet(p.aim, goal)
                fine = True
        elif not fine: pass
        elif kind == PLACE and p.aim not in begins: meet(p.aim, q.aim)
        elif p.aim is not None: fine = begins.get(p.aim) == q.aim
        if not fine: raise Odd(f"{x:#x} became {y:#x}")
        if kind not in ENDS: meet(stop_a, stop_b)
    used = {y + item.tie[0] for y, (_, item, _) in cache_b.items() if item.tie and item.kind != TRAP}
    if any(place >= head and place not in used for place in ties_b): raise Odd("a relocation of no use")
    return steps


def new_ties(new):
    out = {}
    for at, kind, symbol, add in new.relocations[new.text][1]:
        if at in out: raise Odd("two relocations of a place")
        goal = new.in_text(symbol, add) if kind == ABS32 and at >= new.starts[0][0] else None
        out[at] = (kind, symbol, add) if goal is None else (kind, None, goal)
    return out


def main():
    words = [w for w in sys.argv[1:] if w != "--fixed"]
    if len(words) not in (1, 2) or words[0].startswith("-"): sys.exit(USAGE)
    with open(words[0], "rb") as f: data = f.read()
    try:
        obj = Object(data)
        result = settle(obj, "--fixed" in sys.argv)
        made = write(obj, result, "--fixed" in sys.argv)
        steps = same(obj, Object(made))
    except (Odd, IndexError, KeyError, OverflowError, ValueError, struct.error, StopIteration) as why:
        if os.environ.get("TRACE"): raise
        sys.exit(f"{words[0]} stays as it is: {type(why).__name__ if not isinstance(why, Odd) else ''} {why}")
    if len(words) == 2:
        with open(words[1], "wb") as f: f.write(made)
    print(", ".join(f"{k} {v}" for k, v in result[-1].items()) + f", {steps} steps compared")


if __name__ == "__main__": main()
