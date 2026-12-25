#!/usr/bin/env python3
import bisect, collections, heapq, importlib.util, os, struct, sys

USAGE = """usage: tools/share-tails.py OBJECT [OUTPUT]
Makes an arm64 object of Dream smaller, for macOS or Linux. The compiler ends every failing path with its own copy
of the exit of the function: here equal blocks of a function become one, equal ends of paths that only
fail are kept once, and the exits of failing functions once for the whole program. A path that succeeds
gets a jump more only where that saves the longest tails. Functions whose words are not all understood
stay as they are. The instruction handlers also jump without a copy of the target, and are ordered and
padded by the rules of tools/place-handlers.py. The table of the places that can fail keeps the reasons
only: a panic still says what went wrong, but no longer where, since many places share its last instruction.
Prints what it did; without OUTPUT the object stays as it is."""

RET, FAILED, DONE, UNSIGNED, SUBTRACTOR, ADDEND, ALIGN = 0xD65F03C0, 0xEB1F03FF, 0xAB1F03FF, 0, 1, 10, 4
WORTH, FAR_WORTH, PAIR_AHEAD, STEP_AHEAD, NEAR_BY = 5, 6, 9, 6, 850_000
STOPS = 0xD43FE000
OPENED, CLOSED, FAILS = (0xD10043FF, 0xA9007BFD, 0x910003FD), (0xA9407BFD, 0x910043FF), 0x54000002
with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "dream-rare.txt")) as _rare: RARE = frozenset(_rare.read().split())

KEEPS_FRAMES = bool(os.environ.get("DAY_FRAMES"))

sys.dont_write_bytecode = True
_handlers = importlib.util.spec_from_file_location("handlers", os.path.join(os.path.dirname(os.path.abspath(__file__)), "place-handlers.py"))
handlers = importlib.util.module_from_spec(_handlers)
_handlers.loader.exec_module(handlers)
dispatches, shorten = handlers.dispatches, handlers.shorten


def signed(value, bits): return value - (1 << bits) if value >> (bits - 1) else value


def bits_of(w):
    if w & 0x7C000000 == 0x14000000: return 26, 0
    if w & 0xFF000010 == 0x54000000 or w & 0x7E000000 == 0x34000000 or w & 0x3B000000 == 0x18000000: return 19, 5
    if w & 0x7E000000 == 0x36000000: return 14, 5
    return None


def target_of(w, at):
    if w & 0x9F000000 == 0x10000000: return at + signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21)
    field = bits_of(w)
    return field and at + 4 * signed(w >> field[1] & (1 << field[0]) - 1, field[0])


def bare(w):
    if w & 0x9F000000 == 0x10000000: return w & 0x9F00001F
    n, shift = bits_of(w)
    return w & ~((1 << n) - 1 << shift)


def aimed(w, distance):
    if w & 0x9F000000 == 0x10000000: return w | (distance & 3) << 29 | (distance >> 2 & 0x7FFFF) << 5
    n, shift = bits_of(w)
    if not -(1 << n - 1) <= distance >> 2 < 1 << n - 1: sys.exit(f"{w:#x} cannot reach {distance}")
    return w | (distance >> 2 & (1 << n) - 1) << shift


def is_call(w): return w & 0xFC000000 == 0x94000000
def is_jump(w): return w & 0xFC000000 == 0x14000000
def is_literal(w): return w & 0x3B000000 == 0x18000000
def is_last(w): return is_jump(w) or w & 0xFFFFFC1F in (0xD61F0000, 0xD65F0000) or w & 0xFFE0001F == 0xD4200000
def restores(w): return w & 0xFFC003E0 in (0xA94003E0, 0xA8C003E0, 0xF94003E0, 0x6D4003E0, 0x6CC003E0, 0xFD4003E0) or w & 0xFFE00FE0 == 0xF84007E0 or w & 0xFF8003FF == 0x910003FF


def reaches_memory(w): return w & 0x0A000000 == 0x08000000


def keeps_flags(w):
    if reaches_memory(w): return True
    if w & 0x1F000000 in (0x11000000, 0x0B000000) or w & 0x1FE00000 == 0x1A000000: return not w >> 29 & 1
    if w & 0x1F800000 == 0x12000000 or w & 0x1F000000 == 0x0A000000: return w >> 29 & 3 != 3
    return w & 0x1F800000 in (0x12800000, 0x13000000) or w & 0x7F000000 == 0x1B000000 or w & 0x7FE00000 == 0x1A800000


def fields(w): return w & 31, w >> 5 & 31, w >> 10 & 31, w >> 16 & 31


def writes_nothing(w):
    if bits_of(w): return not is_literal(w)
    return w & 0x3BC00000 in (0x39000000, 0x29000000) or w & 0x3BE00C00 in (0x38000000, 0x38200800)


def may_write(w, register): return not writes_nothing(w) and register in (fields(w)[:3] + fields(w)[3:] if reaches_memory(w) else (w & 31,))


def fills_with_zeros(w):
    if w & 0x3FC00000 in (0x39400000, 0x38400000): return w >> 30 != 3
    if w >> 31: return False
    if w & 0x1C000000 == 0x10000000: return w & 0x1F000000 != 0x10000000
    return w & 0x0E000000 == 0x0A000000 and w & 0x1FE00000 != 0x1A400000


def without_extension(w):
    if w & 0x3B20EC00 == 0x38204800: return w | 0x2000, w >> 16 & 31
    if w & 0xBFE0FC00 == 0x8B204000 and 31 not in (w & 31, w >> 5 & 31): return w & 0xDF00FFFF & ~0x200000 & ~0xFC00 | w & 0x1F0000, w >> 16 & 31
    return None


def only_extends(w): return w & 0xFFE0FFE0 == 0x2A0003E0 and w >> 16 & 31 == w & 31 != 31


def narrowed(w):
    if w & 0xFFE0FFE0 == 0xAA0003E0: return w & 0x7FFFFFFF
    if w & 0xFFC00000 == 0xF9400000 and w >> 10 & 0xFFF < 2048 and w & 31 != w >> 5 & 31: return 0xB9400000 | (w >> 10 & 0xFFF) << 11 | w & 0x3FF
    if w & 0xFFE00C00 == 0xF8400000 and w & 31 != w >> 5 & 31: return w ^ 0x40000000
    return None


def is_wide(w): return w & 0x9E000000 == 0x0E000000 or w & 0xDF000000 == 0x5E000000 or w & 0xFFFE0000 == 0x9EAE0000 or w & 0xFE800000 == 0x3C800000 or w & 0xFE000000 == 0xAC000000 or w & 0xFF000000 == 0x9C000000


def moves_whole(w): return w & 0xFFE0FC00 == 0x4EA01C00 and w >> 5 & 31 == w >> 16 & 31


def is_lone(w): return moves_whole(w) or w & 0xFFFFFC00 in (0x4E080400, 0x4E080C00) or w & 0xDFE0FC00 == 0x4EE08400


def leaves(w): return is_call(w) or w & 0xFFFFFC1F == 0xD63F0000 or w >> 24 == 0xD4


def on_stack(w, stores): return w & 0xFFC003E0 in ((0xA90003E0, 0x6D0003E0, 0xF90003E0, 0xFD0003E0) if stores else (0xA94003E0, 0x6D4003E0, 0xF94003E0, 0xFD4003E0))


def knows_frame(w):
    to, base, second, third = fields(w)
    if reaches_memory(w): return base in (29, 31) or not w >> 26 & 1 and (to in (29, 30) or w & 0x3A000000 == 0x28000000 and second in (29, 30))
    if w & 0x1F000000 == 0x11000000 or w & 0x1FE00000 == 0x0B200000: return base in (29, 30, 31) or to in (29, 30) or to == 31 and not w >> 29 & 1
    return to in (29, 30) or w >> 25 & 7 == 5 and (base in (29, 30) or third in (29, 30))


def is_kept(w):
    kept = range(8, 16) if w >> 26 & 1 else range(19, 31)
    return w & 31 in kept and (w >> 28 & 3 == 3 or w >> 10 & 31 in kept)


def is_trap(w): return w & 0xFFE0001F == 0xD4200000 and not KEEPS_FRAMES


def is_move(w): return w & 0xFFE0FFE0 == 0xAA0003E0


def sets_frame(w): return w & 0xFFC003FF == 0x910003FD


def is_frame_free(w):
    if reaches_memory(w): return w >> 5 & 31 != 29 and (on_stack(w, True) or on_stack(w, False) or w >> 26 & 1 or 29 not in fields(w))
    if w & 0x1F000000 == 0x11000000 or w & 0x1F800000 in (0x12000000, 0x13000000): return 29 not in fields(w)[:2]
    if w & 0x1F800000 == 0x12800000 or w & 0x1F000000 == 0x10000000: return w & 31 != 29
    return 29 not in fields(w)


def moves_stack(w):
    if not reaches_memory(w): return w & 0x1F000000 == 0x11000000 and w & 31 == 31 and not w >> 29 & 1 or w & 0x1FE00000 == 0x0B200000 and w & 31 == 31
    return w >> 5 & 31 == 31 and (w & 0x3A800000 == 0x28800000 or w & 0x3B200400 == 0x38000400)


def return_kept(w):
    if not reaches_memory(w) or w >> 26 & 1 or w >> 5 & 31 != 31 or 30 not in ((w & 31, w >> 10 & 31) if w & 0x3A000000 == 0x28000000 else (w & 31,)): return None
    return not w >> 22 & 1


def knows_return(w):
    if reaches_memory(w): return 30 in fields(w)
    if w & 0x1F800000 == 0x12800000: return w & 31 == 30
    if w & 0x1F000000 == 0x11000000 or w & 0x1F800000 in (0x12000000, 0x13000000): return 30 in fields(w)[:2]
    return 30 in fields(w)


def is_tested(w): return w & 0xFF000010 == 0x54000000 and w & 14 != 14 or w & 0x7E000000 == 0x34000000
def opposite(w): return w ^ (1 if w >> 24 == 0x54 else 1 << 24)


def paired_with(w):
    return {0xF9400000: (0xA9400000, 8), 0xB9400000: (0x29400000, 4), 0xFD400000: (0x6D400000, 8), 0x3DC00000: (0xAD400000, 16)}.get(w & 0xFFC00000)


class Item:
    __slots__ = "word", "aim", "ties", "old", "seat"

    def __init__(self, word, aim, ties, old):
        self.word, self.aim, self.ties, self.old, self.seat = word, aim, ties, old, None


class Odd(Exception): pass


def read_function(words, start, end, ties):
    code, data, tables, work = {}, {}, {}, [start]
    while work:
        at = work.pop()
        while at not in code:
            if not start <= at < end: raise Odd("runs out")
            w = words[at // 4]
            aim = None if at in ties else target_of(w, at)
            code[at] = aim
            if w & 0x9F000000 == 0x10000000:
                a, b, c = words[at // 4 + 1:at // 4 + 4]
                if w & 31 != 16 or a & 0xFFE0FFFF != 0xB8A05A11 or b != 0x8B110210 or c != 0xD61F0200: raise Odd("address")
                rows, place = [], aim
                while start <= place < end and (not rows or place < min((r for r in rows if r > aim), default=end)):
                    row = aim + signed(words[place // 4], 32)
                    if row % 4 or not start <= row < end: break
                    rows.append(row)
                    place += 4
                if not rows: raise Odd("empty table")
                tables[aim] = rows
                work += rows
                for i in range(len(rows)): data[aim + 4 * i] = aim
            elif is_literal(w):
                size = 16 if w >> 30 == 2 and w >> 26 & 1 else 8 if w >> 30 == 1 else 4
                if not (start <= aim and aim + size <= end): raise Odd("literal outside")
                for i in range(0, size, 4): data.setdefault(aim + i, aim)
            elif aim is not None and not is_call(w) and start <= aim < end: work.append(aim)
            if w >> 16 == 0: raise Odd("data reached")
            if is_last(w): break
            at += 4
    if any(a in code for a in data): raise Odd("data and code")
    for at in range(start, end, 4):
        if at not in code and at not in data and words[at // 4] not in (0, 0xD503201F): raise Odd("unknown words")
    return code, data, tables


class Function:
    def __init__(self, words, start, end, ties):
        self.start, self.end = start, end
        code, data, self.tables = read_function(words, start, end, ties)
        self.items = [Item(words[a // 4] if code[a] is None else bare(words[a // 4]), code[a], ties.get(a, ()), a) for a in sorted(code)]
        self.data = [(a, words[a // 4]) for a in sorted(data)]
        self.owner = data
        self.became = {}

    def inside(self, a): return a[0] == "jump" if isinstance(a, tuple) else a is not None and self.start <= a < self.end

    def label(self, a):
        while a in self.became: a = self.became[a]
        return a

    def aim_of(self, item):
        return self.label(item.aim) if self.inside(item.aim) else item.aim

    def key(self, item): return item.word, self.aim_of(item), item.ties

    def used(self):
        out = {self.label(r) for rows in self.tables.values() for r in rows} | {self.start}
        for item in self.items:
            if self.inside(item.aim) and item.aim not in self.owner: out.add(self.aim_of(item))
        return out

    def sweep(self):
        while True:
            used, kept, falls = self.used(), [], True
            for item in self.items:
                if not falls and item.old not in used: continue
                falls = not is_last(item.word)
                kept.append(item)
            again, self.items = len(kept) != len(self.items), []
            for i, item in enumerate(kept):
                if is_jump(item.word) and self.inside(item.aim) and item.old not in self.became:
                    goal = self.aim_of(item)
                    if goal != item.old and self.inside(goal):
                        self.became[item.old], again = goal, True
                        if i + 1 < len(kept) and kept[i + 1].old == goal: continue
                self.items.append(item)
            if not again: return

    def forgets(self, i):
        for item in self.items[i:i + 24]:
            w = item.word
            if item.ties or w & 0x7FE00000 == 0x1A800000 and w >> 13 & 7 != 1: return False
            if w & 0x7F000000 in (0x2B000000, 0x6B000000, 0x31000000, 0x71000000): return True
            if not keeps_flags(w): return False
        return False

    def carry(self):
        items, used, gone = self.items, self.used(), set()
        plain = lambda i, j: not any(items[n].ties or n > i and items[n].old in used for n in range(i, j + 1))
        for i in range(1, len(items) - 2):
            w, test, sums = items[i].word, items[i + 1].word, items[i + 2].word
            flag = w & 31
            if w != 0x12000000 | flag << 5 | flag or not plain(i - 1, i + 2): continue
            if test == 0x7100041F | flag << 5 and (sums & 0x7FE0FC00 == 0x3A000000 or sums & 0x7FE0E800 == 0x1A802000 and self.forgets(i + 3)): made = 0x1A9F37E0 | flag
            elif test == 0x6B0003FF | flag << 16 and sums & 0x7FE0FC00 == 0x7A000000: made = 0x1A9F27E0 | flag
            else: continue
            if flag in (sums >> 5 & 31, sums >> 16 & 31): continue
            j = i - 1
            while j > 0 and items[j].word != made and keeps_flags(items[j].word) and not may_write(items[j].word, flag) and plain(j - 1, j): j -= 1
            if items[j].word != made or items[j].ties: continue
            gone |= {i, i + 1}
            n = i + 3
            while n < len(items) and (keeps_flags(items[n].word) or items[n].word & 0x3FE0FC00 == 0x3A000000) and flag not in fields(items[n].word): n += 1
            if sums & 31 == flag or n < len(items) and items[n].word in (0x1A9F37E0 | flag, 0x1A9F27E0 | flag) and items[j].old not in used and not any(flag in fields(items[k].word) for k in range(j + 1, i)): gone.add(j)
        self.items = [item for i, item in enumerate(items) if i not in gone]
        return len(gone)

    def extended(self):
        used, items, gone, whole = self.used(), self.items, 0, set()
        for i, item in enumerate(items):
            own = only_extends(item.word)
            found = None if item.ties else (None, item.word & 31) if own else without_extension(item.word)
            if not found or found[1] == 31: continue
            word, register = found
            j = i
            while j > 0 and items[j].old not in used and not is_last(items[j - 1].word) and not leaves(items[j - 1].word):
                j -= 1
                if j not in whole and may_write(items[j].word, register): break
            else: continue
            if items[j].word & 31 != register or items[j].ties: continue
            if not fills_with_zeros(items[j].word):
                unread = not any(bits_of(one.word) or one.aim is not None or register in fields(one.word) for one in items[j + 1:i])
                less = narrowed(items[j].word) if own and unread else None
                if less is None: continue
                items[j].word = less
            if own: whole.add(i)
            else: item.word = word
            gone += 1
        self.items = [item for i, item in enumerate(items) if i not in whole]
        return gone

    def drops(self, i, register):
        used = self.used()
        for item in self.items[i:]:
            w = item.word
            if item.old in used or is_jump(w) or leaves(w) or item.aim is not None: return False
            if w & 0xFFFFFC1F == 0xD61F0000: return True
            if w >> 25 & 7 == 7 and register in fields(w) or reaches_memory(w) and w >> 26 & 1 and register in (w & 31, w >> 10 & 31): return False
        return False

    def lone(self):
        used, items, gone = self.used(), self.items, set()
        if not any(item.word & 0xFFFFFC1F == 0xD61F0000 for item in items) or any(item.word == RET or is_wide(item.word) and not is_lone(item.word) for item in items): return 0
        for i, item in enumerate(items):
            w = item.word
            if moves_whole(w): item.word = 0x1E604000 | w & 0x3FF
            if w & 0xFFFFFC00 == 0x4E080C00: item.word = 0x9E670000 | w & 0x3FF
            if w & 0xFFFFFC00 != 0x4E080400: continue
            to, value = w & 31, w >> 5 & 31
            if to == value and item.old not in used:
                gone.add(i)
                continue
            item.word = 0x1E604000 | w & 0x3FF
            j = i + 1
            while j < len(items) and items[j].old not in used and items[j].word & 0x9FFFFC00 in (0x0E080400, 0x0E080C00) and items[j].word & 31 not in (to, value): j += 1
            if item.old in used or j == len(items) or items[j].old in used: continue
            after = items[j].word
            if after & 0xDFE0FC00 != 0x4EE08400 or to == after >> 5 & 31 == after >> 16 & 31: continue
            if after & 31 != to and not self.drops(j + 1, to): continue
            if after >> 5 & 31 == to: items[j].word = after & ~0x3E0 | value << 5
            else: items[j].word = after & ~0x1F0000 | value << 16
            gone.add(i)
        self.items = [item for i, item in enumerate(items) if i not in gone]
        return len(gone)

    def way_out(self, i, index):
        out = []
        for _ in range(12):
            if i is None or i == len(self.items): return None
            item = self.items[i]
            if is_jump(item.word): i = index.get(self.aim_of(item)); continue
            out.append(item.word)
            if item.word == RET: return tuple(out)
            if is_last(item.word) or item.aim is not None: return None
            i += 1

    def hands_on(self, i, index):
        if i + 1 >= len(self.items): return False
        after = self.items[i + 1]
        if after.word != FAILS: return self.way_out(i + 1, index) == (*CLOSED, RET)
        return self.way_out(index.get(self.aim_of(after)), index) == (*CLOSED, FAILED, RET) and self.way_out(i + 2, index) == (*CLOSED, DONE, RET)

    def frameless(self):
        items, gone = self.items, set()
        code = [item.word for item in items]
        for part in (OPENED, CLOSED):
            for i in range(len(code)):
                if tuple(code[i:i + len(part)]) == part: gone |= set(range(i, i + len(part)))
        calls = [i for i, w in enumerate(code) if leaves(w)]
        if not gone or not calls or any(knows_frame(w) for i, w in enumerate(code) if i not in gone): return False
        index = {item.old: i for i, item in enumerate(items)}
        if not all(is_call(code[i]) and self.hands_on(i, index) for i in calls): return False
        for i in calls: items[i].word = 0x14000000
        for i in gone: self.became[items[i].old] = items[i + 1].old
        self.items = [item for i, item in enumerate(items) if i not in gone]
        self.sweep()
        return True

    def handed(self, names):
        items, used, opening = self.items, self.used(), False
        for item in items:
            w = item.word
            opening = w & 0xFFC003FF == 0xD10003FF or opening and (sets_frame(w) or on_stack(w, True) and is_kept(w))
            if not opening and w & 0xFFC003FF != 0x910003FF and not (on_stack(w, False) and is_kept(w)) and knows_frame(w): return 0
        index, gone = {item.old: i for i, item in enumerate(items)}, set()
        ways = sum(item.word == RET and i > 0 and items[i - 1].word != FAILED for i, item in enumerate(items))
        for i in range(len(items) - 4):
            call = items[i]
            if not is_call(call.word) or call.aim not in names or names[call.aim].endswith(".link") or items[i + 1].word != FAILS: continue
            j = i + 2
            while j < len(items) - 2 and on_stack(items[j].word, False) and is_kept(items[j].word): j += 1
            left = tuple(item.word for item in items[i + 2:j + 1])
            if left[-1] & 0xFFC003FF != 0x910003FF or len(left) == 1 or ways > 1 and len(left) > 2: continue
            if (items[j + 1].word, items[j + 2].word) != (DONE, RET) or any(items[k].old in used for k in range(i, j + 3)): continue
            if self.way_out(index.get(self.aim_of(items[i + 1])), index) != (*left, FAILED, RET): continue
            gone |= {i, i + 1, j + 2}
            items[j + 1] = Item(0x14000000, call.aim, call.ties, call.old)
        self.items = [item for i, item in enumerate(items) if i not in gone]
        self.sweep()
        return len(gone) // 3

    def cleared(self):
        items, index = self.items, {item.old: i for i, item in enumerate(self.items)}
        came = {i: None for i in [0] + [index[self.label(r)] for rows in self.tables.values() for r in rows]}
        work = list(came)
        while work:
            i = work.pop()
            item, carry = items[i], came[i]
            w = item.word
            goal = index[self.aim_of(item)] if self.inside(item.aim) and item.aim not in self.owner else None
            taken = after = carry
            if w in (DONE, FAILED): after = w == FAILED
            elif w & 0xFFFFFFFE == FAILS: taken, after = w == FAILS, w != FAILS
            elif item.aim is None and not keeps_flags(w) or leaves(w): after = None
            for n, c in ((goal, taken), (None if is_last(w) else i + 1, after)):
                if n is None or n == len(items): continue
                if n not in came: came[n] = c
                elif came[n] == c or came[n] is None: continue
                else: came[n] = None
                work.append(n)
        gone = {i for i, item in enumerate(items) if item.word == DONE and came.get(i) is False and i + 1 < len(items)}
        for i in gone: self.became[items[i].old] = items[i + 1].old
        self.items = [item for i, item in enumerate(items) if i not in gone]
        return len(gone)

    def paired(self):
        items, used, gone = self.items, self.used(), set()
        for i, item in enumerate(items):
            w, pair = item.word, paired_with(item.word)
            to, base = w & 31, w >> 5 & 31
            if i in gone or not pair or item.ties or not w >> 26 & 1 and to == base: continue
            passed = []
            for j in range(i + 1, min(i + PAIR_AHEAD, len(items))):
                if items[j].old in used: break
                if j in gone: continue
                v = items[j].word
                far = (v >> 10 & 0xFFF) - (w >> 10 & 0xFFF)
                if v & 0xFFC003E0 == w & 0xFFC003E0 and not items[j].ties and abs(far) == 1 and v & 31 != to and min(v >> 10 & 0xFFF, w >> 10 & 0xFFF) < 64 and not any(v & 31 in fields(x) for x in passed):
                    low, high = (w, v) if far > 0 else (v, w)
                    item.word = pair[0] | (low >> 10 & 0xFFF) << 15 | (high & 31) << 10 | base << 5 | low & 31
                    gone.add(j)
                    break
                if items[j].aim is not None or is_last(v) or leaves(v) or may_write(v, base) or reaches_memory(v) and not v >> 22 & 1: break
                passed.append(v)
        for i, item in enumerate(items):
            w, before = item.word, items[i - 1].word if i else 0
            if i and i - 1 not in gone and item.old not in used and is_move(w) and is_move(before) and (w & 31, w >> 16 & 31) in ((before >> 16 & 31, before & 31), (before & 31, before >> 16 & 31)): gone.add(i)
        self.items = [item for i, item in enumerate(items) if i not in gone]
        return len(gone)

    def folded(self):
        items, used, gone = self.items, self.used(), set()
        for i, item in enumerate(items):
            w = item.word
            if w & 0xFFC003FF not in (0xD10003FF, 0x910003FF): continue
            opens, size, j, bottom = w >> 30 & 1, w >> 10 & 0xFFF, i, None
            while bottom is None:
                n = j + 1 if opens else j - 1
                if not 0 <= n < len(items) or items[max(j, n)].old in used or not on_stack(items[n].word, opens): break
                j = n
                if items[j].word >> 15 & 0x7F == 0 and (items[j].word >> 28 & 3 == 2 or items[j].word >> 10 & 31 == 0): bottom = j
            if bottom is None: continue
            kept = items[bottom].word
            if kept >> 28 & 3 == 2:
                if size > 504: continue
                item.word = (kept if opens else kept & ~0x01000000) | 0x00800000 | ((-size if opens else size) >> 3 & 0x7F) << 15
            else:
                if size > 255: continue
                item.word = kept & ~0x01000000 | (0xC00 if opens else 0x400) | ((-size if opens else size) & 0x1FF) << 12
            gone.add(bottom)
        for i in gone: self.became[items[i].old] = items[i + 1].old
        self.items = [item for i, item in enumerate(items) if i not in gone]
        return len(gone)

    def stepped(self):
        items, used, gone = self.items, self.used(), set()
        for i, item in enumerate(items):
            base = item.word >> 5 & 31
            if item.word & 0xFFFFFC00 != 0xF9400000 or item.ties or base in (31, item.word & 31): continue
            for j in range(i + 1, min(i + STEP_AHEAD, len(items))):
                v = items[j].word
                if items[j].old in used or items[j].aim is not None or is_last(v) or leaves(v): break
                if v & 0xFFC003FF == 0x91000000 | base << 5 | base and v >> 10 & 0xFFF < 256 and not items[j].ties:
                    item.word = 0xF8400400 | (v >> 10 & 0xFFF) << 12 | item.word & 0x3FF
                    gone.add(j)
                    break
                if base in fields(v): break
        self.items = [item for i, item in enumerate(items) if i not in gone]
        return len(gone)

    def unread_frame(self):
        gone = {i for i, item in enumerate(self.items) if sets_frame(item.word)}
        if not gone or not all(item.aim is not None or is_call(item.word) or is_frame_free(item.word) for i, item in enumerate(self.items) if i not in gone): return 0
        for i in gone: self.became[self.items[i].old] = self.items[i + 1].old
        self.items = [item for i, item in enumerate(self.items) if i not in gone]
        return len(gone)

    def goals(self):
        index = {item.old: i for i, item in enumerate(self.items)}
        rows = {index[self.label(r)] for rows in self.tables.values() for r in rows if self.label(r) in index}
        out = []
        for i, item in enumerate(self.items):
            goal = index.get(self.aim_of(item)) if self.inside(item.aim) and item.aim not in self.owner else None
            out.append(([] if goal is None else [goal]) + ([] if is_last(item.word) or i + 1 == len(self.items) else [i + 1]) + (list(rows) if item.word & 0xFFFFFC1F == 0xD61F0000 else []))
        return out, rows

    def repeats(self, goals):
        n = len(goals)
        seen, low, held, out, stack, count = [0] * n, [0] * n, [False] * n, [False] * n, [], 0
        for root in range(n):
            work = [] if seen[root] else [(root, 0)]
            while work:
                i, k = work.pop()
                if k: low[i] = min(low[i], low[goals[i][k - 1]])
                else:
                    count += 1
                    seen[i] = low[i] = count
                    held[i] = True
                    stack.append(i)
                while k < len(goals[i]):
                    to = goals[i][k]
                    k += 1
                    if not seen[to]:
                        work += (i, k), (to, 0)
                        break
                    if held[to]: low[i] = min(low[i], seen[to])
                else:
                    if low[i] != seen[i]: continue
                    ring = stack[stack.index(i):]
                    del stack[-len(ring):]
                    for j in ring: held[j], out[j] = False, len(ring) > 1 or j in goals[j]
        return out

    def rests(self, goals, rows):
        kept = [None] * len(self.items)
        kept[0] = False
        for i in rows: kept[i] = False
        work = [0, *rows]
        while work:
            i = work.pop()
            said = return_kept(self.items[i].word)
            now = kept[i] if said is None else said
            for to in goals[i]:
                if kept[to] is None or kept[to] and not now:
                    kept[to] = now
                    work.append(to)
        return kept

    def movable(self, rare):
        goals, rows = self.goals()
        fails, rings, kept, used = self.cold(), self.repeats(goals), self.rests(goals, rows), self.used()
        for i, item in enumerate(self.items):
            w, aim = item.word, self.aim_of(item)
            if i == 0 or item.old in used: yield None
            if not (fails[i] or rare and not rings[i]) or w & 0x9F000000 == 0x10000000 or w & 0xFFFFFC1F == 0xD61F0000 or is_literal(w) or self.inside(item.aim) and not (isinstance(aim, tuple) and aim[0] == "exit") or any(len(tie) == 2 and tie[0] & 0xFFFFFFFF >= 512 for tie in item.ties if isinstance(tie, tuple)): yield None
            else: yield item, self.key(item), "last" if is_last(w) else "call" if is_call(w) or w & 0xFFFFFC1F == 0xD63F0000 else "own" if moves_stack(w) or knows_return(w) else "", bool(kept[i])

    def part(self, places, parts):
        out = []
        for item in self.items:
            place = places.get(item.old)
            if place is None: out.append(item)
            elif place:
                old = ("jump", item.old)
                self.became[item.old] = old
                out.append(Item(0x14000000 if place[1] else 0x94000000, ("part", place[0]), (), old))
        self.items = out

    def cold(self):
        index = {item.old: i for i, item in enumerate(self.items)}
        state = [False] * len(self.items)
        lost = lambda aim: state[index[aim]] if aim in index else isinstance(aim, tuple) and (FAILED in aim[1] or is_trap(aim[1][0]))
        changed = True
        while changed:
            changed = False
            for i in range(len(self.items) - 1, -1, -1):
                if state[i]: continue
                item = self.items[i]
                w, aim = item.word, self.aim_of(item)
                if w == RET: now = i > 0 and self.items[i - 1].word == FAILED
                elif w & 0xFFE0001F == 0xD4200000: now = True
                elif is_jump(w): now = lost(aim)
                elif is_last(w): now = False
                else:
                    now = i + 1 < len(self.items) and state[i + 1]
                    if now and not is_call(w) and not is_literal(w) and aim is not None: now = lost(aim)
                if now: state[i] = changed = True
        return state

    def merge(self, rare):
        while True:
            state, groups = self.cold(), collections.defaultdict(list)
            if rare: state = [fails or not turns for fails, turns in zip(state, self.repeats(self.goals()[0]))]
            keys = [self.key(item) for item in self.items]
            for i, item in enumerate(self.items):
                if is_last(item.word) and not item.word & 0xFFFFFC1F == 0xD61F0000: groups[keys[i], keys[i - 1] if i else None].append(i)
            gone, replaced = set(), {}
            for ends in groups.values():
                for j in range(1, len(ends)):
                    best = (0, None)
                    for k in range(max(0, j - 40), j):
                        a, b = ends[k], ends[j]
                        if a in gone: continue
                        n = 0
                        while b - n > a and a - n >= 0 and keys[a - n] == keys[b - n] and a - n not in gone and b - n not in gone and a - n not in replaced and b - n not in replaced:
                            if n and is_last(self.items[a - n].word): break
                            n += 1
                        if n > best[0]: best = n, a
                    n, a = best
                    b = ends[j]
                    while n > 0:
                        first = b - n + 1
                        enters = first > 0 and not is_last(self.items[first - 1].word)
                        if not enters or n > 1 and state[first] or n >= WORTH: break
                        n -= 1
                    if n < 1: continue
                    first = b - n + 1
                    enters = first > 0 and not is_last(self.items[first - 1].word)
                    for i in range(first, b + 1):
                        self.became[self.items[i].old] = self.label(self.items[a - (b - i)].old)
                        gone.add(i)
                    if enters: replaced[first] = self.items[a - n + 1].old
            if not gone: return
            out = []
            for i, item in enumerate(self.items):
                if i in replaced:
                    old = ("jump", item.old)
                    out.append(Item(0x14000000, replaced[i], (), old))
                elif i not in gone: out.append(item)
            self.items = out
            self.sweep()

    def straight(self, near):
        index, used, gone = {item.old: item for item in self.items}, self.used(), set()
        lone = lambda item: item is not None and is_jump(item.word) and not item.ties and not isinstance(item.aim, tuple) and not self.inside(item.aim) and near(self.start, item.aim)
        for i, item in enumerate(self.items):
            if not is_tested(item.word) or item.ties or not self.inside(item.aim): continue
            goal, after = index.get(self.aim_of(item)), self.items[i + 1:i + 3]
            if lone(goal): item.aim = goal.aim
            elif len(after) == 2 and goal is after[1] and lone(after[0]) and after[0].old not in used:
                item.word, item.aim = opposite(item.word), after[0].aim
                gone.add(after[0].old)
        self.items = [item for item in self.items if item.old not in gone]
        self.sweep()

    def exits(self):
        for i, item in enumerate(self.items):
            if is_trap(item.word): yield i, i
            if item.word != RET or i == 0: continue
            before = self.items[i - 1].word
            first = i - (before in (FAILED, DONE))
            while first > 0 and restores(self.items[first - 1].word): first -= 1
            if before == FAILED or i - first + 1 >= FAR_WORTH: yield first, i

    def share(self, shared):
        out, last = [], 0
        for first, i in list(self.exits()):
            key = tuple(item.word for item in self.items[first:i + 1])
            if key not in shared: continue
            out += self.items[last:first]
            enters = first > 0 and not is_last(self.items[first - 1].word)
            used = self.used()
            for j in range(first, i + 1):
                if self.items[j].old in used and j > first and key[j - first:] not in shared: break
            else:
                far = False
                for j in range(first, i + 1): self.became[self.items[j].old] = ("exit", key[j - first:])
                for item in self.items:
                    if item.word & 0x7E000000 == 0x36000000 and self.inside(item.aim) and self.aim_of(item) == ("exit", key): far = True
                far = far or any(self.label(r) == ("exit", key) for rows in self.tables.values() for r in rows)
                if enters or far:
                    old = ("jump", self.items[first].old)
                    if far:
                        for j in range(first, i + 1): self.became[self.items[j].old] = old if j == first else ("exit", key[j - first:])
                    out.append(Item(0x14000000, ("exit", key), (), old))
                last = i + 1
                continue
            last = first
        self.items = out + self.items[last:]


def is_rare(name):
    name = name.removeprefix("_")
    return name in RARE or name.partition(".")[0] in RARE


def find_parts(functions, names):
    line, ids = [], {}
    for f in functions:
        line += f.movable(is_rare(names[f.start]))
        line.append(None)
    keys = [-1 if one is None else ids.setdefault(one[1], len(ids)) for one in line]
    groups, n, found = collections.defaultdict(list), 1, []
    for i, key in enumerate(keys):
        if key >= 0: groups[key].append(i)
    while groups:
        n += 1
        longer = collections.defaultdict(list)
        for k, places in enumerate(groups.values()):
            if len(places) < 2: continue
            for i in places:
                if keys[i + n - 1] >= 0: longer[k, keys[i + n - 1]].append(i)
        groups = {k: places for k, places in longer.items() if len(places) > 1}
        for places in groups.values():
            kinds = [line[places[0] + j][2] for j in range(n)]
            if kinds[-1] == "last": found.append((places, n, True, 0))
            elif not any(kinds[:-1]) and kinds[-1] != "own":
                places = [i for i in places if line[i][3]]
                found.append((places, n, False, kinds[-1] != "call"))
    won = lambda k, count: count * (found[k][1] - 1) - found[k][1] - found[k][3]
    heap = [(-won(k, len(places)), k) for k, (places, *_) in enumerate(found) if won(k, len(places)) > 1]
    heapq.heapify(heap)
    taken, instead, parts = bytearray(len(line)), {}, []
    while heap:
        hoped, k = heapq.heappop(heap)
        places, n, ends, returns = found[k]
        free, end = [], 0
        for i in places:
            if i >= end and not any(taken[i:i + n]):
                free.append(i)
                end = i + n
        real = won(k, len(free))
        if real < 2: continue
        if real < -hoped:
            heapq.heappush(heap, (-real, k))
            continue
        for i in free:
            taken[i:i + n] = b"\1" * n
            for j in range(n): instead[line[i + j][0].old] = () if j else (len(parts), ends)
        body = [Item(one.word, key[1], one.ties, one.old) for one, key, *_ in line[free[0]:free[0] + n]]
        if not ends:
            if returns: body.append(Item(RET, None, (), None))
            elif is_call(body[-1].word): body[-1].word = 0x14000000
            else: body[-1].word &= ~0x200000
        parts.append(body)
    for f in functions: f.part(instead, parts)
    return parts, len(taken) and sum(len(places) == 2 for places in instead.values())


def layout(function, at, align):
    at = -(-at // align) * align
    function.place = at
    for item in function.items:
        item.seat = at
        at += 4
    function.pool = {}
    for a, _ in function.data:
        function.pool[a] = at
        at += 4
    return at


def stopping(words, starts, ties, reasons):
    goals, out = set(), list(words)
    for i, w in enumerate(words):
        goal = target_of(w, 4 * i) if is_call(w) and 4 * i not in ties else None
        if goal is None or not 0 <= goal < starts[1] or goal == starts[0] or 4 * i < starts[1]: continue
        goals.add(goal)
        out[i] = STOPS | reasons[4 * i] << 5
    if len(goals) > 1: sys.exit("the runtime is called in several places")
    return out, next(iter(goals), None)


def squeeze(words, size, names, ties, reasons):
    front = handlers.read_heat()[0]
    stands = lambda a: (0, a) if handlers.told(names.get(a, "")) in front else (a,)
    near = lambda a, b: all(abs(x - y) < NEAR_BY for x in stands(a) for y in stands(b))
    starts = sorted(a for a in names if a < size)
    words, stop = stopping(words, starts, ties, reasons)
    reason_of, traps = {words[a // 4]: reason for a, reason in reasons.items()}, {}
    if any(reason_of[words[a // 4]] != reason or not is_trap(words[a // 4]) for a, reason in reasons.items()): sys.exit("the traps have unexpected reasons")
    ends = dict(zip(starts, starts[1:] + [size]))
    functions, odd, carried, extended, alone, bare_calls, folds, unread, hands, clear, pairs, steps = [], collections.Counter(), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
    for start in starts:
        try:
            f = Function(words, start, ends[start], ties)
            f.sweep()
            carried += f.carry()
            extended += f.extended()
            alone += f.lone()
            bare_calls += f.frameless()
            hands += f.handed(names)
            clear += f.cleared()
            if not KEEPS_FRAMES: unread += f.unread_frame()
            if not any(item.word & 0xFFFFFC1F == 0xD61F0000 for item in f.items): pairs += f.paired()
            folds += f.folded()
            steps += f.stepped()
            f.merge(is_rare(names[start]))
            f.straight(near)
            functions.append(f)
        except Odd as why:
            odd[str(why)] += 1
            functions.append((start, ends[start]))
    known = [f for f in functions if isinstance(f, Function)]
    counts = collections.Counter()
    for f in known:
        for first, i in f.exits(): counts[tuple(item.word for item in f.items[first:i + 1])] += 1
    shared = {k for k, n in counts.items() if n > 1 and (n - 1) * (len(k) - 1) > 1 or n > 1 and is_trap(k[0])}
    for f in known:
        f.share(shared)
        f.sweep()
    parts, sites = ([], 0) if KEEPS_FRAMES else find_parts(known, names)
    needed = {a[1] for a in [f.aim_of(item) for f in known for item in f.items] + [item.aim for part in parts for item in part] if isinstance(a, tuple) and a[0] == "exit"}

    order, half, seats = [], sum(4 * len(f.items) if isinstance(f, Function) else f[1] - f[0] for f in functions) // 2, {}
    at, placed_exits = 0, False
    raw = {}
    for f in functions:
        if at >= half and not placed_exits:
            placed_exits = True
            for key in sorted(needed, key=lambda k: (-len(k), k)):
                seats[key] = at
                at += 4 * len(key)
            for item in (item for part in parts for item in part):
                item.seat = at
                at += 4
        if isinstance(f, Function): at = layout(f, at, ALIGN)
        else:
            at = -(-at // ALIGN) * ALIGN
            raw[f[0]] = at
            at += f[1] - f[0]
    total = -(-(at - size) // 64) * 64
    if total > 0: sys.exit("nothing to win")
    new_size = size + total
    body = bytearray(new_size)
    moves = {}
    for f in functions:
        if isinstance(f, Function):
            seat_of = {item.old: item.seat for item in f.items}
            f.seat_of = seat_of
            for a, place in f.pool.items(): moves[a] = place
            for a in range(f.start, f.end, 4):
                goal = f.label(a)
                if goal in seat_of: moves[a] = seat_of[goal]
            moves[f.start] = f.place

    def moved(a):
        if a in moves: return moves[a]
        start = starts[bisect.bisect_right(starts, a) - 1]
        if start in raw: return raw[start] + a - start
        sys.exit(f"nothing is left of {a:#x} in {names[start]}")

    def put(at, w):
        if w in reason_of and at >= starts[1]: traps[at] = reason_of[w]
        struct.pack_into("<I", body, at, aimed(0x94000000, moved(stop) - at) if w & 0xFFFFE01F == STOPS else w)

    for key, at in seats.items():
        for i, w in enumerate(key): put(at + 4 * i, w)
    for f in functions:
        if not isinstance(f, Function):
            start, end = f
            for a in range(start, end, 4):
                w = words[a // 4]
                goal = None if a in ties else target_of(w, a)
                if goal in ends and not start <= goal < end: w = aimed(bare(w), moved(goal) - (raw[start] + a - start))
                put(raw[start] + a - start, w)
            continue
        for item in f.items:
            w, aim = item.word, f.aim_of(item)
            if aim is None: put(item.seat, w); continue
            if isinstance(aim, tuple): goal = seats[aim[1]] if aim[0] == "exit" else parts[aim[1]][0].seat if aim[0] == "part" else f.seat_of[aim]
            elif aim in f.pool: goal = f.pool[aim]
            else: goal = f.seat_of[aim] if aim in f.seat_of else moved(aim)
            put(item.seat, aimed(w, goal - item.seat))
        for a, w in f.data:
            owner = f.owner[a]
            if owner in f.tables:
                goal = f.label(f.tables[owner][(a - owner) // 4])
                w = f.seat_of[goal] - f.pool[owner] & 0xFFFFFFFF
            put(f.pool[a], w)

    for item in (item for part in parts for item in part):
        put(item.seat, item.word if item.aim is None else aimed(item.word, (seats[item.aim[1]] if isinstance(item.aim, tuple) else moved(item.aim)) - item.seat))
    alive = {item.old: item.seat for items in [f.items for f in known] + parts for item in items}

    def stays(a):
        start = starts[bisect.bisect_right(starts, a) - 1]
        return raw[start] + a - start if start in raw else alive.get(a)

    return body, moved, stays, traps, sorted(seats.values()) + [part[0].seat for part in parts], {"code": f"{size} -> {new_size}", "functions": len(known), "left alone": dict(odd), "shared exits": len(seats), "carry tests gone": carried, "extensions gone": extended, "copies of lanes gone": alone, "frames gone": bare_calls, "stack moves folded": folds, "frame registers unread": unread, "last calls": hands, "carries clear": clear, "loads paired": pairs, "steps folded": steps, "parts": len(parts), "taken from": sites}


def arranged(body, moved, stays, traps, names, seats, ties):
    size = len(body)
    names = {moved(a): handlers.told(name) for a, name in names.items()}
    starts = sorted(set(names) | set(seats))
    body, target_of, stats = handlers.arranged(list(struct.unpack(f"<{size // 4}I", body)), names, starts, dict(zip(starts, starts[1:] + [size])), {stays(a) for a in ties})

    def arrives(a):
        start = starts[bisect.bisect_right(starts, a) - 1]
        return target_of[start] + a - start

    return body, lambda a: arrives(moved(a)), lambda a: None if stays(a) is None else arrives(stays(a)), {arrives(a): reason for a, reason in traps.items()}, stats


def uleb(data, at):
    value = bits = 0
    while True:
        b = data[at]
        value |= (b & 127) << bits
        at, bits = at + 1, bits + 7
        if b < 128: return value, at


def put_uleb(value):
    out = bytearray()
    while value > 127:
        out.append(value & 127 | 128)
        value >>= 7
    out.append(value)
    return bytes(out)


def reasons_in(data, at, end, shifts):
    reasons = {}
    while True:
        place, = struct.unpack_from("<I", data, at)
        at += 4
        if place == 0xFFFFFFFF: break
        while True:
            word, at = uleb(data, at)
            if word & 15 == 0: break
            if word & 15 == 15: continue
            place += word >> 4
            reasons[shifts.get(place, place)] = word & 15
            for _ in range(2): _, at = uleb(data, at)
    if at != end: sys.exit("the table of the traps ends elsewhere")
    return reasons


def told(data, at, traps, start):
    out, last = bytearray(4), 0
    for place, reason in sorted((place - start, reason) for place, reason in traps.items() if place > start):
        out += put_uleb(place - last << 4 | reason) + b"\0\0"
        last = place
    out += b"\0\xFF\xFF\xFF\xFF"
    data[at:at + len(out)] = out
    return len(out)


def rewrite_elf(data):
    data = bytearray(data)
    if struct.unpack_from("<2H", data, 16) != (1, 183): sys.exit("not an arm64 object")
    table, = struct.unpack_from("<Q", data, 40)
    sections = [struct.unpack_from("<2I4Q2I2Q", data, table + 64 * i) for i in range(struct.unpack_from("<H", data, 60)[0])]
    index = next(i for i, s in enumerate(sections) if s[1] == 1 and s[2] & 4)
    _, _, _, _, offset, size, *_ = sections[index]
    words = list(struct.unpack_from(f"<{size // 4}I", data, offset))
    symtab = next(s for s in sections if s[1] == 2)
    symbols = [struct.unpack_from("<I2BH2Q", data, symtab[4] + 24 * i) for i in range(symtab[5] // 24)]
    strings = sections[symtab[6]][4]
    names = {s[4]: bytes(data[strings + s[0]:data.index(0, strings + s[0])]).decode() for s in symbols if s[1] & 15 == 2 and s[3] == index}
    starts = sorted(names)
    if starts[0] or any(s[1] & 15 not in (2, 3) for s in symbols if s[3] == index): sys.exit("unexpected symbols")
    shifts = {}
    for start, end in zip(starts, starts[1:] + [size]):
        if dispatches(words[start // 4:end // 4]): shifts.update(shorten(words, start, end)[0])
    ties, rows = collections.defaultdict(tuple), {}
    for i, s in enumerate(sections):
        if s[1] == 4: rows[i] = [struct.unpack_from("<2Qq", data, s[4] + 24 * k) for k in range(s[5] // 24)]
        if s[1] == 4 and s[7] == index:
            rows[i] = [(shifts.get(a, a), info, more) for a, info, more in rows[i]]
            for a, info, more in rows[i]: ties[a] += (info, more),
    read = [(more - a, i, k, a, symbols[info >> 32][3]) for i, kept in rows.items() if sections[i][7] == index for k, (a, info, more) in enumerate(kept) if a < starts[1] and symbols[info >> 32][1] & 15 == 3 and sections[symbols[info >> 32][3]][1:3] == (1, 2)]
    if len(read) != 2 or read[0][4] != read[1][4]: sys.exit("the runtime reads the traps in another way")
    (first, *_), (end, *last, home) = sorted(read)
    if any(symbols[info >> 32][3] == home and more > first and [i, k] != last for i, kept in rows.items() for k, (_, info, more) in enumerate(kept) if [i, k] not in ([row[1], row[2]] for row in read)): sys.exit("the table of the traps is used elsewhere")
    body, moved, stays, traps, seats, stats = squeeze(words, size, names, ties, reasons_in(data, sections[home][4] + first, sections[home][4] + end, shifts))
    body, moved, stays, traps, placed = arranged(body, moved, stays, traps, names, seats, ties)
    if len(body) > size: sys.exit("nothing to win")
    for i, kept in rows.items():
        if sections[i][7] == index: kept = [(stays(a), info, more) for a, info, more in kept if stays(a) is not None]
        for k, (a, info, more) in enumerate(kept):
            name, kind, _, section, value, _ = symbols[info >> 32]
            if section == index and kind & 15 == 3: more = moved(shifts.get(more, more))
            elif section == index and more: sys.exit("a relocation into a function")
            struct.pack_into("<2Qq", data, sections[i][4] + 24 * k, a, info, more)
        struct.pack_into("<Q", data, table + 64 * i + 32, 24 * len(kept))
    places = sorted({moved(a) for a in starts} | {len(body)})
    for i, (name, kind, other, section, value, _) in enumerate(symbols):
        if section != index or kind & 15 == 3: continue
        value = moved(value)
        struct.pack_into("<2Q", data, symtab[4] + 24 * i + 8, value, places[bisect.bisect_right(places, value)] - value)
    struct.pack_into("<Q", data, table + 64 * home + 32, first + told(data, sections[home][4] + first, traps, moved(0)))
    struct.pack_into("<q", data, sections[last[0]][4] + 24 * last[1] + 16, first + last[2])
    data[offset:offset + size] = body + bytes(size - len(body))
    struct.pack_into("<Q", data, table + 64 * index + 32, len(body))
    struct.pack_into("<Q", data, table + 64 * index + 48, 1 << handlers.ALIGN)
    return data, {**stats, **placed}


def rewrite(data):
    data = bytearray(data)
    magic, cpu, _, kind, count, _, flags, _ = struct.unpack_from("<8I", data)
    if (magic, cpu, kind) != (0xFEEDFACF, 0x100000C, 1): sys.exit("not an arm64 Mach-O object")
    at, commands = 32, {}
    for _ in range(count):
        command, length = struct.unpack_from("<2I", data, at)
        commands[command] = at
        at += length
    segment = commands[0x19]
    sections = [segment + 72 + 80 * i for i in range(struct.unpack_from("<I", data, segment + 64)[0])]
    section_names = [bytes(data[s:s + 16]).rstrip(b"\0") for s in sections]
    text = sections[0]
    address, size, offset, _, reloff, nreloc = struct.unpack_from("<2Q4I", data, text + 32)
    if section_names[0] != b"__text" or address or flags & 0x2000 or 0x29 in commands or 0x2E in commands: sys.exit("unexpected object")
    words = list(struct.unpack_from(f"<{size // 4}I", data, offset))
    symoff, nsyms, stroff, strsize = struct.unpack_from("<4I", data, commands[2] + 8)
    symbols = [struct.unpack_from("<IBBHQ", data, symoff + 16 * i) for i in range(nsyms)]
    text_of = lambda n: bytes(data[stroff + n:data.index(0, stroff + n)]).decode()
    names = {s[4]: text_of(s[0]) for s in symbols if s[1] & 0xE == 0xE and s[2] == 1}
    starts, shifts = sorted(names), {}
    for start, end in zip(starts, starts[1:] + [size]):
        if dispatches(words[start // 4:end // 4]): shifts.update(shorten(words, start, end)[0])
    ties, relocations = collections.defaultdict(tuple), [struct.unpack_from("<iI", data, reloff + 8 * i) for i in range(nreloc)]
    relocations = [(shifts.get(a, a), info) for a, info in relocations]
    for a, info in relocations: ties[a] += info,
    readonly = section_names.index(b"__const")
    where, length, start, _, _, n = struct.unpack_from("<2Q4I", data, sections[readonly] + 32)
    read = sorted((symbols[info & 0xFFFFFF][4], info & 0xFFFFFF) for a, info in relocations if a < starts[1] and info >> 28 == UNSIGNED and symbols[info & 0xFFFFFF][2] == readonly + 1)
    if len(read) != 2 or n or any(s[1] & 0xE == 0xE and s[2] == readonly + 1 and s[4] >= read[0][0] and i not in (read[0][1], read[1][1]) for i, s in enumerate(symbols)): sys.exit("the runtime reads the traps in another way")
    (first, _), (end, last) = read
    body, moved, stays, traps, seats, stats = squeeze(words, size, names, ties, reasons_in(data, start + first - where, start + end - where, shifts))
    body, moved, stays, traps, placed = arranged(body, moved, stays, traps, names, seats, ties)
    struct.pack_into("<Q", data, sections[readonly] + 40, first - where + told(data, start + first - where, traps, moved(0)))
    symbols[last] = *symbols[last][:4], first
    new_size = len(body)
    total = new_size - size
    arrival = lambda a: moved(a) if a < size else a + total
    fresh = [(0, 0x0E, 1, 0, at) for at in seats]
    dynamic = commands[0xB]
    _, nlocal, iext, _, iundef, _ = struct.unpack_from("<6I", data, dynamic + 8)
    if iext != nlocal: sys.exit("unexpected order of symbols")
    kept = []
    for a, info in relocations:
        a = stays(a)
        if a is None: continue
        if info >> 28 in (UNSIGNED, SUBTRACTOR) and info >> 25 & 3 == 3:
            if any(body[a:a + 8]) or (symbols[info & 0xFFFFFF][2] == 1) != (info >> 28 == SUBTRACTOR): sys.exit("unexpected distance")
            info ^= 1 << 25
        kept.append((a, info))

    kept.sort(key=lambda row: row[0])

    def renumber(info):
        if info >> 27 & 1 and info >> 28 != ADDEND and info & 0xFFFFFF >= nlocal: return info + len(fresh)
        return info

    new_text_relocs = b"".join(struct.pack("<iI", a, renumber(info)) for a, info in kept)
    for index, s in enumerate(sections):
        where, length, start, _, relocs, n = struct.unpack_from("<2Q4I", data, s + 32)
        if index == 0: continue
        if section_names[index] == b"__compact_unwind":
            struct.pack_into("<2Q", data, s + 32, where + total, 0)
            struct.pack_into("<2I", data, s + 56, 0, 0)
            continue
        for r in range(relocs, relocs + 8 * n, 8):
            a, info = struct.unpack_from("<iI", data, r)
            struct.pack_into("<I", data, r + 4, renumber(info))
            if info >> 27 & 1 or info >> 28 == ADDEND: continue
            if info >> 28 != UNSIGNED or info >> 25 & 3 != 3: sys.exit("unexpected relocation")
            value, = struct.unpack_from("<Q", data, start + a)
            struct.pack_into("<Q", data, start + a, arrival(value))
        struct.pack_into("<Q", data, s + 32, where + total)
    for i, (name, kind, section, extra, value) in enumerate(symbols):
        if kind & 0xE == 0xE: struct.pack_into("<Q", data, symoff + 16 * i + 8, arrival(value))

    own = b"l_day$tlv$init\0\0"
    for i, (name, kind, section, extra, value) in enumerate(symbols):
        if kind & 0xE == 0xE and data[sections[section - 1] + 64] in (0x11, 0x12): struct.pack_into("<I", data, symoff + 16 * i, strsize)

    old_symbols = bytes(data[symoff:symoff + 16 * nsyms])
    new_symbols = old_symbols[:16 * nlocal] + b"".join(struct.pack("<IBBHQ", *s) for s in fresh) + old_symbols[16 * nlocal:]
    pieces = [(offset, size, bytes(body)), (reloff, 8 * nreloc, new_text_relocs), (symoff, 16 * nsyms, new_symbols), (stroff + strsize, 0, own)]
    pieces.sort()
    result, last, cuts = bytearray(), 0, []
    for start, length, piece in pieces:
        result += data[last:start]
        cuts.append((start, start + length, len(piece) - length))
        result += piece
        last = start + length
    result += data[last:]
    shifted = lambda o: o + sum(d for _, end, d in cuts if o >= end) if o else 0
    for index, s in enumerate(sections):
        start, _, relocs = struct.unpack_from("<3I", data, s + 48)
        struct.pack_into("<I", result, s + 48, shifted(start))
        struct.pack_into("<I", result, s + 56, shifted(relocs))
    struct.pack_into("<Q", result, text + 40, new_size)
    struct.pack_into("<I", result, text + 52, handlers.ALIGN)
    struct.pack_into("<I", result, text + 60, len(kept))
    for field, change in ((32, total), (48, total)):
        struct.pack_into("<Q", result, segment + field, struct.unpack_from("<Q", data, segment + field)[0] + change)
    struct.pack_into("<4I", result, commands[2] + 8, shifted(symoff), nsyms + len(fresh), shifted(stroff), strsize + len(own))
    struct.pack_into("<I", result, dynamic + 12, nlocal + len(fresh))
    struct.pack_into("<I", result, dynamic + 16, iext + len(fresh))
    struct.pack_into("<I", result, dynamic + 24, iundef + len(fresh))
    indirect, = struct.unpack_from("<I", data, dynamic + 56)
    if indirect: struct.pack_into("<I", result, dynamic + 56, shifted(indirect))
    return result, {**stats, **placed}


if len(sys.argv) not in (2, 3): sys.exit(USAGE)
with open(sys.argv[1], "rb") as f: given = f.read()
result, found = (rewrite_elf if given[:4] == b"\x7fELF" else rewrite)(given)
if len(sys.argv) == 3:
    with open(sys.argv[2], "wb") as f: f.write(result)
print(", ".join(f"{k} {v}" for k, v in found.items()))
