#!/usr/bin/env python3
import bisect, collections, re, struct, subprocess, sys

USAGE = """usage: tools/share-tails-elf.py OBJECT [OUTPUT]
What share-tails.py does, for an x86-64 ELF object of Dream: equal blocks of a function become one, equal
ends of paths that only fail are kept once, the exits of failing functions once for the whole program,
and jumps are as short as they can be. A path that succeeds never gets an instruction more.
Prints what it did; without OUTPUT the object stays as it is."""

ABSOLUTE, NEAR = 1, 110
FAILED, RET, TRAP = b"\xf9", b"\xc3", b"\x0f\x0b"
LINE = re.compile(r"^\s*([0-9a-f]+):\t([0-9a-f ]+)\t(.*)$")
RESTORES = re.compile(r"(pop |add +rsp,0x|vzeroupper)")


class Item:
    __slots__ = "code", "kind", "aim", "field", "ties", "old", "seat", "wide", "text"

    def __init__(self, code, kind, aim, field, ties, old, text):
        self.code, self.kind, self.aim, self.field, self.ties, self.old, self.text = code, kind, aim, field, ties, old, text
        self.seat, self.wide = None, False

    def size(self):
        if self.kind == "jump": return 5 if self.wide else 2
        if self.kind == "branch": return 6 if self.wide else 2
        return len(self.code)

    def is_last(self): return self.kind == "jump" or self.kind == "leave"


def jump_to(aim, old): return Item(b"\xe9", "jump", aim, 0, (), old, "jmp")


def item_of(at, code, text, ties):
    if not ties:
        first = code[0]
        if first in (0xE9, 0xEB): return Item(b"\xe9", "jump", int(text.split()[1], 16), 0, (), at, text)
        if 0x70 <= first < 0x80 or first == 0x0F and 0x80 <= code[1] < 0x90:
            return Item(bytes([(first if first != 0x0F else code[1]) & 15]), "branch", int(text.split()[1], 16), 0, (), at, text)
        if first == 0xE8: return Item(b"\xe8\0\0\0\0", "aims", int(text.split()[1], 16), 1, (), at, text)
        if "[rip+" in text:
            goal = int(re.search(r"# ([0-9a-f]+)", text)[1], 16)
            wanted = struct.pack("<i", goal - at - len(code))
            places = [i for i in range(1, len(code) - 3) if code[i:i + 4] == wanted]
            if len(places) != 1: sys.exit(f"{text}: where is the distance")
            i = places[0]
            return Item(code[:i] + bytes(4) + code[i + 4:], "aims", goal, i, (), at, text)
    leaves = code in (RET, TRAP, b"\xcc") or text.startswith("jmp")
    return Item(code, "leave" if leaves else "plain", None, 0, ties, at, text)


class Function:
    def __init__(self, items, start, end, entries):
        self.start, self.end, self.items, self.entries, self.became = start, end, items, entries, {}

    def inside(self, a): return a[0] == "jump" if isinstance(a, tuple) else a is not None and self.start <= a < self.end

    def label(self, a):
        while a in self.became: a = self.became[a]
        return a

    def aim_of(self, item): return self.label(item.aim) if self.inside(item.aim) else item.aim
    def key(self, item): return item.kind, item.code, self.aim_of(item), item.ties

    def used(self):
        out = {self.label(a) for a in self.entries} | {self.start}
        for item in self.items:
            if self.inside(item.aim): out.add(self.aim_of(item))
        return out

    def sweep(self):
        while True:
            used, kept, falls = self.used(), [], True
            for item in self.items:
                if not falls and item.old not in used: continue
                falls = not item.is_last()
                kept.append(item)
            again, self.items = len(kept) != len(self.items), []
            for i, item in enumerate(kept):
                if item.kind == "jump" and self.inside(item.aim) and item.old not in self.became:
                    goal = self.aim_of(item)
                    if goal != item.old and self.inside(goal):
                        self.became[item.old], again = goal, True
                        if i + 1 < len(kept) and kept[i + 1].old == goal: continue
                self.items.append(item)
            if not again: return

    def cold(self):
        index = {item.old: i for i, item in enumerate(self.items)}
        state = [False] * len(self.items)
        changed = True
        while changed:
            changed = False
            for i in range(len(self.items) - 1, -1, -1):
                if state[i]: continue
                item = self.items[i]
                aim = self.aim_of(item)
                fails = isinstance(aim, tuple) or aim in index and state[index[aim]]
                if item.code == RET: now = i > 0 and self.items[i - 1].code == FAILED
                elif item.code == TRAP: now = True
                elif item.kind == "jump": now = fails
                elif item.kind == "leave": now = False
                else: now = i + 1 < len(self.items) and state[i + 1] and (item.kind != "branch" or fails)
                if now: state[i] = changed = True
        return state

    def merge(self):
        while True:
            state, groups = self.cold(), collections.defaultdict(list)
            keys = [self.key(item) for item in self.items]
            for i, item in enumerate(self.items):
                if item.is_last() and item.code != TRAP and not item.text.startswith("jmp    QWORD"):
                    groups[keys[i], keys[i - 1] if i else None].append(i)
            gone, replaced = set(), {}
            for ends in groups.values():
                for j in range(1, len(ends)):
                    best = (0, None)
                    for k in range(max(0, j - 40), j):
                        a, b = ends[k], ends[j]
                        if a in gone: continue
                        n = 0
                        while b - n > a and a - n >= 0 and keys[a - n] == keys[b - n] and not {a - n, b - n} & gone and a - n not in replaced and b - n not in replaced:
                            if n and self.items[a - n].is_last(): break
                            n += 1
                        if n > best[0]: best = n, a
                    n, a = best
                    b = ends[j]
                    while n > 0:
                        first = b - n + 1
                        enters = first > 0 and not self.items[first - 1].is_last()
                        if not enters or state[first] and sum(self.items[i].size() for i in range(first, b + 1)) > 5: break
                        n -= 1
                    if n < 1: continue
                    first = b - n + 1
                    enters = first > 0 and not self.items[first - 1].is_last()
                    for i in range(first, b + 1):
                        self.became[self.items[i].old] = self.label(self.items[a - (b - i)].old)
                        gone.add(i)
                    if enters: replaced[first] = self.items[a - n + 1].old
            if not gone: return
            out = []
            for i, item in enumerate(self.items):
                if i in replaced: out.append(jump_to(replaced[i], ("jump", item.old)))
                elif i not in gone: out.append(item)
            self.items = out
            self.sweep()

    def exits(self):
        for i, item in enumerate(self.items):
            if item.code != RET or i == 0 or self.items[i - 1].code != FAILED: continue
            first = i - 1
            while first > 0 and RESTORES.match(self.items[first - 1].text): first -= 1
            yield first, i

    def share(self, shared):
        aims = collections.defaultdict(list)
        at = 0
        places = []
        for item in self.items:
            places.append(at)
            at += item.size()
            if self.inside(item.aim): aims[self.aim_of(item)].append(places[-1])
        out, last = [], 0
        for first, i in list(self.exits()):
            key = tuple(item.code for item in self.items[first:i + 1])
            if key not in shared: continue
            enters = first > 0 and not self.items[first - 1].is_last()
            used = self.used()
            if any(self.items[j].old in used and key[j - first:] not in shared for j in range(first + 1, i + 1)): continue
            cost = 5 if enters else 0
            for j in range(first, i + 1): cost += 4 * sum(abs(p - places[j]) < NEAR for p in aims[self.items[j].old])
            if cost >= sum(len(c) for c in key): continue
            out += self.items[last:first]
            for j in range(first, i + 1): self.became[self.items[j].old] = ("exit", key[j - first:])
            if enters: out.append(jump_to(("exit", key), ("jump", self.items[first].old)))
            last = i + 1
        self.items = out + self.items[last:]


def varint(data, at):
    value = shift = 0
    while True:
        byte = data[at]
        at += 1
        value |= (byte & 127) << shift
        shift += 7
        if byte < 128: return value, at


def packed(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def places_moved(data, at, moved, starts, ends):
    out, begun = bytearray(), at
    while True:
        start, = struct.unpack_from("<I", data, at)
        at += 4
        if start == 0xFFFFFFFF: break
        rows, place, name, line = [], start, 0, 0
        while True:
            value, at = varint(data, at)
            kind, rest = value & 15, value >> 4
            if kind == 0: break
            if kind == 15:
                name = rest
                continue
            step, at = varint(data, at)
            column, at = varint(data, at)
            place, line = place + rest, line + (step >> 1 ^ -(step & 1))
            goal = moved(place)
            if goal is not None: rows.append((goal, kind, name, line, column))
        if not rows: continue
        rows.sort()
        base = moved(start)
        if base is None: base = rows[0][0]
        out += struct.pack("<I", base)
        place, name, line = base, 0, 0
        for goal, kind, new_name, new_line, column in rows:
            if new_name != name: out += packed(new_name << 4 | 15)
            step = new_line - line
            out += packed(goal - place << 4 | kind) + packed(step << 1 ^ step >> 63) + packed(column)
            place, name, line = goal, new_name, new_line
        out.append(0)
    out += b"\xff\xff\xff\xff"
    if len(out) > at - begun: sys.exit("the table of places grows")
    return begun, bytes(out)


def rewrite(name):
    data = bytearray(open(name, "rb").read())
    if data[:6] != b"\x7fELF\2\1" or struct.unpack_from("<HH", data, 16) != (1, 62): sys.exit("not an x86-64 ELF object")
    table, = struct.unpack_from("<Q", data, 40)
    count, names = struct.unpack_from("<HH", data, 60)
    heads = [struct.unpack_from("<IIQQQQIIQQ", data, table + 64 * i) for i in range(count)]
    text_of = lambda at: bytes(data[at:data.index(0, at)]).decode()
    called = {text_of(heads[names][4] + h[0]): i for i, h in enumerate(heads)}
    text, ties_at, symbols, strings = called[".text"], called[".rela.text"], called[".symtab"], called[".strtab"]
    offset, size = heads[text][4:6]
    rows = [struct.unpack_from("<IBBHQQ", data, a) for a in range(heads[symbols][4], sum(heads[symbols][4:6]), 24)]
    owners = {i: r[4] for i, r in enumerate(rows) if r[3] == text}
    starts = sorted({r[4] for r in rows if r[3] == text and r[1] & 15 == 2})
    ends = dict(zip(starts, starts[1:] + [size]))
    opaque = [r[4] for r in rows if r[3] == text and text_of(heads[strings][4] + r[0]) == "dream_attach"]
    if starts[0] != 0 or opaque != [0]: sys.exit("where does the code start")
    ties, places = collections.defaultdict(list), None
    for a in range(heads[ties_at][4], sum(heads[ties_at][4:6]), 24):
        at, info, add = struct.unpack_from("<QQq", data, a)
        if info >> 32 in owners: sys.exit("code aims at code by a relocation")
        if at < ends[0] and info & 0xFFFFFFFF == 24 and rows[info >> 32][3] == called[".rodata"] and places is None: places = add - at
        ties[at].append((info, add))
    aimed = collections.defaultdict(set)
    for i, h in enumerate(heads):
        if h[1] != 4 or i == ties_at: continue
        for a in range(h[4], h[4] + h[5], 24):
            at, info, add = struct.unpack_from("<QQq", data, a)
            if info >> 32 not in owners: continue
            if info & 0xFFFFFFFF != ABSOLUTE: sys.exit("unexpected relocation")
            goal = owners[info >> 32] + add
            aimed[starts[bisect.bisect_right(starts, goal) - 1]].add(goal)
    listing = subprocess.run(["objdump", "-d", "-w", "-M", "intel", name], capture_output=True, text=True, check=True).stdout
    parts, tie_places = collections.defaultdict(list), sorted(ties)
    for line in listing.splitlines():
        found = LINE.match(line)
        if not found: continue
        at, code, words = int(found[1], 16), bytes.fromhex(found[2]), found[3].strip()
        if at < ends[0]: continue
        if "(bad)" in words: sys.exit(f"{at:#x} is no code")
        i = bisect.bisect_left(tie_places, at)
        own = ()
        while i < len(tie_places) and tie_places[i] < at + len(code):
            own += tuple((tie_places[i] - at, *t) for t in ties[tie_places[i]])
            i += 1
        parts[starts[bisect.bisect_right(starts, at) - 1]].append(item_of(at, code, words, own))
    functions = []
    for start in starts[1:]:
        entries = aimed[start]
        for goal in entries:
            if not any(item.old == goal for item in parts[start]): sys.exit(f"{goal:#x} is inside an instruction")
        functions.append(Function(parts[start], start, ends[start], entries))
    for f in functions:
        for item in f.items:
            if item.kind == "aims" and f.inside(item.aim): f.entries.add(item.aim)
            if isinstance(item.aim, int) and not f.inside(item.aim) and item.aim not in ends: sys.exit(f"{item.text} aims into a function")
        f.sweep()
        f.merge()
    counts = collections.Counter(tuple(item.code for item in f.items[a:b + 1]) for f in functions for a, b in f.exits())
    shared = {k for k, n in counts.items() if n > 2}
    for f in functions:
        f.share(shared)
        f.sweep()
    needed = {a[1] for f in functions for item in f.items for a in [f.aim_of(item)] if isinstance(a, tuple) and a[0] == "exit"}
    needed |= {a[1] for f in functions for e in f.entries for a in [f.label(e)] if isinstance(a, tuple) and a[0] == "exit"}

    seats, where = {}, {0: 0}
    goals = [(f, item, f.aim_of(item)) for f in functions for item in f.items if item.aim is not None]
    while True:
        at = ends[0]
        for key in sorted(needed, key=lambda k: (-len(k), k)):
            seats[key] = at
            at += sum(map(len, key))
        for f in functions:
            f.place = at
            for item in f.items:
                item.seat = where[item.old] = at
                at += item.size()
        grew = False
        for f, item, aim in goals:
            goal = seats[aim[1]] if isinstance(aim, tuple) and aim[0] == "exit" else where[aim]
            item.field = item.field if item.kind == "aims" else goal
            if item.kind != "aims" and not item.wide and not -128 <= goal - item.seat - 2 < 128: item.wide = grew = True
        if not grew: break
    fresh = at
    body = bytearray(b"\xcc" * fresh)
    body[:ends[0]] = data[offset:offset + ends[0]]
    for key, at in seats.items(): body[at:at + sum(map(len, key))] = b"".join(key)
    out = [(a, *t) for a in tie_places if a < ends[0] for t in ties[a]]
    for f in functions:
        for item in f.items:
            code = item.code
            if item.kind == "jump": code = b"\xe9" + struct.pack("<i", item.field - item.seat - 5) if item.wide else b"\xeb" + struct.pack("<b", item.field - item.seat - 2)
            elif item.kind == "branch":
                code = bytes([0x0F, 0x80 | code[0]]) + struct.pack("<i", item.field - item.seat - 6) if item.wide else bytes([0x70 | code[0]]) + struct.pack("<b", item.field - item.seat - 2)
            elif item.kind == "aims":
                aim = f.aim_of(item)
                goal = seats[aim[1]] if isinstance(aim, tuple) and aim[0] == "exit" else where[aim]
                code = code[:item.field] + struct.pack("<i", goal - item.seat - len(code)) + code[item.field + 4:]
            body[item.seat:item.seat + len(code)] = code
            out += [(item.seat + a, info, add) for a, info, add in item.ties]
    by_start = {f.start: f for f in functions}

    def moved(a):
        if a < ends[0]: return a
        f = by_start[starts[bisect.bisect_right(starts, a) - 1]]
        goal = f.label(a)
        if isinstance(goal, tuple) and goal[0] == "exit": return seats[goal[1]]
        return where.get(goal)

    data[offset:offset + fresh] = body
    struct.pack_into("<Q", data, table + 64 * text + 32, fresh)
    out.sort()
    base = heads[ties_at][4]
    for i, row in enumerate(out): struct.pack_into("<QQq", data, base + 24 * i, *row)
    struct.pack_into("<Q", data, table + 64 * ties_at + 32, 24 * len(out))
    for i, h in enumerate(heads):
        if h[1] != 4 or i == ties_at: continue
        for a in range(h[4], h[4] + h[5], 24):
            at, info, add = struct.unpack_from("<QQq", data, a)
            if info >> 32 in owners: struct.pack_into("<q", data, a + 16, moved(owners[info >> 32] + add) - (0 if rows[info >> 32][1] & 15 == 3 else moved(owners[info >> 32])))
    if places is not None:
        at = heads[called[".rodata"]][4]
        begun, table_of_places = places_moved(data, at + places + 0, moved, starts, ends)
        data[begun:begun + len(table_of_places)] = table_of_places
    for i, r in enumerate(rows):
        if r[3] != text or r[4] == 0: continue
        f = by_start.get(r[4])
        if not f: sys.exit("a name inside a function")
        a = heads[symbols][4] + 24 * i
        struct.pack_into("<QQ", data, a + 8, f.place, sum(item.size() for item in f.items))
    return data, f"code {size} -> {fresh}, functions {len(functions)}, shared exits {len(seats)}"


if len(sys.argv) not in (2, 3): sys.exit(USAGE)
result, found = rewrite(sys.argv[1])
if len(sys.argv) == 3:
    with open(sys.argv[2], "wb") as f: f.write(result)
print(found)
