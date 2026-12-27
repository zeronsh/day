import collections, random

NOP = 0xD503201F


def fields(w):
    d, n, a, m, group = w & 31, w >> 5 & 31, w >> 10 & 31, w >> 16 & 31, w >> 25 & 15
    if group >> 1 == 4:
        kind = w >> 23 & 7
        if kind < 2: return (0,), ()
        if kind == 5: return (0,), (0,) if w >> 29 & 3 == 3 else ()
        return (0,), (5,)
    if group & 7 == 5:
        if w >> 24 & 31 == 27: return (0,), (5, 16, 10)
        if w >> 21 & 0x7FF in (0x6D6, 0x2D6, 0x6D6 | 0x400): return (0,), (5,)
        if w >> 21 & 0xFF == 0xD2: return (), (5,) if w >> 11 & 1 else (5, 16)
        return (0,), (5, 16)
    if group & 5 == 4 and not w >> 26 & 1:
        load = w >> 22 & 3
        if w >> 27 & 7 == 5: return ((0, 10), (5,)) if load & 1 else ((), (5, 0, 10))
        if w >> 27 & 7 == 7:
            more = (16,) if not w >> 24 & 1 and w >> 21 & 1 else ()
            return ((0,), (5, *more)) if load else ((), (5, 0, *more))
    return None


def registers(w):
    found = fields(w)
    return found and tuple({w >> at & 31 for at in side} for side in found)


def renamed(w, old, new, side):
    for at in fields(w)[side]:
        if w >> at & 31 == old: w = w & ~(31 << at) | new << at
    return w


def turns(w): return w >> 26 & 31 == 5 or w >> 24 == 0x54 or w >> 25 & 63 in (26, 27) or w >> 25 == 0x6B or w >> 24 == 0xD4


def straight(image, at, end, heads):
    out = []
    while at < end and len(out) < 24:
        w = image.words[at >> 2]
        if turns(w) or out and at in heads: break
        out.append(at)
        at += 4
    return out


def spare(image, at, end, heads, rows):
    run = straight(image, at, end, heads)
    if len(run) < 3 or any(pc in image.ties for pc in run[:1]): return None
    took = [registers(image.words[pc >> 2]) for pc in run]
    if took[0] is None or len(took[0][0]) != 1: return None
    old, = took[0][0]
    if old > 15: return None
    use = next((i for i in range(1, len(run)) if took[i] is None or old in took[i][0] | took[i][1]), None)
    if use is None or took[use] is None or old not in took[use][1] or old not in took[use][0]: return None
    for new in range(28):
        if new == 18 or new in took[0][1]: continue
        for i in range(1, len(run)):
            if took[i] is None or new in took[i][0] and new not in took[i][1]: break
            if new in took[i][1]:
                if i <= use or image.words[run[i] >> 2] & 0xFFE0FFE0 == 0xAA0003E0: break
                return {run[0]: renamed(image.words[run[0] >> 2], old, new, 0), run[use]: renamed(image.words[run[use] >> 2], old, new, 1)}, f"x{old} becomes x{new}, which is read at {run[i]:x}"
    return None


def is_read(image, at, heads, loaded):
    waiting = set(loaded)
    for pc in straight(image, at + 4, at + 100, heads):
        took = registers(image.words[pc >> 2])
        if took is None: return False
        used = waiting & took[1]
        if used and (len(loaded) == 1 or len(used) == 1): return True
        waiting -= took[0]
        if used or not waiting: return False
    return False


def written(image, at, heads):
    out = set()
    while at not in heads and at - 4 not in image.starts and image.words[at - 4 >> 2] >> 26 != 5:
        at -= 4
        found = registers(image.words[at >> 2])
        if found: out |= found[0]
    return out


def flag(image, at, end, heads, rows):
    w, after = image.words[at >> 2], image.words[at + 4 >> 2]
    goal = at + 4 + 4 * ((after >> 5 & 0x7FFFF ^ 1 << 18) - (1 << 18))
    if after >> 24 == 0x54 and 0 <= goal < 4 * len(image.words) and image.words[goal >> 2] >> 21 == 0x6A1: return None
    if image.words[image.whose(at) >> 2:end >> 2].count(w) > 1: return None
    if w >> 29 & 1 and (w >> 24 & 31 == 17 or w >> 24 & 31 == 11) and after >> 24 == 0x54: return {at: NOP if w & 31 == 31 else w & ~(1 << 29)}, "the flags are not set"


def stack(image, at, end, heads, rows):
    w = image.words[at >> 2]
    if w >> 5 & 31 != 31: return None
    if w >> 22 & 1 and not is_read(image, at, heads, {w & 31}): return None
    if w >> 22 in (0x3E4, 0x3E5) and w >> 10 & 0xFFF < 0xFF0: return {at: w + (1 << 10)}, "the place on the stack is 8 further"
    if w >> 22 in (0x2A4, 0x2A5) and w >> 15 & 127 < 60: return {at: w + (1 << 15)}, "the pair on the stack is 8 further"


def swapped(image, at, end, heads, rows):
    w = image.words[at >> 2]
    if w >> 22 not in (0x2A4, 0x2A5) or w & 31 == w >> 10 & 31: return None
    if w & 31 in (29, 30, 31) or w >> 5 & 31 == 31 and w & 31 >= 19: return None
    if w >> 22 & 1 and not is_read(image, at, heads, {w & 31, w >> 10 & 31}): return None
    return {at: w & ~0x7C1F | (w & 31) << 10 | w >> 10 & 31}, "the two words of a pair are swapped"


def tail(image, at, end, heads, rows):
    w = image.words[at >> 2]
    if w >> 26 != 5 or at in image.ties: return None
    goal = at + 4 * ((w & 0x3FFFFFF ^ 1 << 25) - (1 << 25))
    if not 0 <= goal < 4 * len(image.words) - 40 or goal in image.starts: return None
    run = straight(image, goal, goal + 96, set())
    if not 3 <= len(run) < 20: return None
    key = lambda pc: image.word_at(pc)
    last = run[-1] + 4
    for other in rows.get(image.words[last >> 2], ()):
        if other == last or image.words[last >> 2] != 0xD65F03C0: continue
        differ = [i for i, pc in enumerate(run) if key(pc) != key(other - 4 * len(run) + 4 * i)]
        if len(differ) != 1 or differ[0] == len(run) - 1: continue
        own, others = (registers(image.words[pc >> 2]) for pc in (run[differ[0]], other - 4 * len(run) + 4 * differ[0]))
        lost = own and own[0] - (others[0] if others else set())
        if lost and lost & written(image, at, heads) & set(range(19, 29)) and not turns(image.words[other - 4 * len(run) + 4 * differ[0] >> 2]):
            to = other - 4 * len(run)
            return {at: w & 0xFC000000 | (to - at >> 2) & 0x3FFFFFF}, f"the end at {goal:x} is joined with the one at {to:x}, instruction {differ[0]} of {len(run)} is another one"


def ahead(image, at, end, heads, rows):
    if at + 4 in heads or at in image.ties or at + 4 in image.ties: return None
    w, after = image.words[at >> 2], image.words[at + 4 >> 2]
    x, y = registers(w), registers(after)
    if x is None or y is None or w >> 22 not in (0x2A5,): return None
    second = w >> 10 & 31
    if second in y[1] and second != 31 and w & 31 not in y[1]: return {at: after, at + 4: w}, f"what reads the second register of a pair, x{second}, goes ahead of the load"


def order(image, at, end, heads, rows):
    if at + 4 in heads or at in image.ties or at + 4 in image.ties: return None
    w, after = image.words[at >> 2], image.words[at + 4 >> 2]
    x, y = registers(w), registers(after)
    if x is None or y is None or w >> 22 != 0x3E4 or after >> 22 != 0x3E5: return None
    if w >> 5 & 31 == 31 or after >> 5 & 31 == 31 or y[0] & (x[0] | x[1]) or w >> 5 & 31 == after >> 5 & 31 or after >> 5 & 31 == 20: return None
    n, bases = image.bounds.index(image.whose(at)) + 1, {w >> 5 & 31, after >> 5 & 31}
    function = image.words[image.whose(at) >> 2:image.bounds[n] >> 2 if n < len(image.bounds) else None]
    if w >> 10 & 0xFFF != after >> 10 & 0xFFF and any(x & 0xFFE0FFE0 == 0xAA0003E0 and {x & 31, x >> 16 & 31} == bases for x in function): return None
    if any(x & 0x9F000000 == 0x91000000 and {x & 31, x >> 5 & 31} == bases for x in function): return None
    return {at: after, at + 4: w}, "a load goes ahead of a store that may write its place"


def elsewhere(image, steady):
    for i, w in enumerate(image.words[:-1]):
        at, after = 4 * i, image.words[i + 1]
        if w >> 24 & 159 != 16 or at in image.ties or after >> 22 & 0x3F9 != 0x2A0 or w & 31 not in (after & 31, after >> 10 & 31) or image.starts[image.whose(at)] in steady: continue
        for far in (-2, -1, 1, 2, 3):
            place = ((w >> 5 & 0x7FFFF ^ 1 << 18) - (1 << 18)) + far
            yield at, ({at: w & ~0xFFFFE0 | (place & 0x7FFFF) << 5}, f"the place to return to is {4 * far} further")


KINDS = {"a spare register that is in use": spare, "a dropped flag": flag, "a wrong stack offset": stack, "a pair with swapped words": swapped,
    "a tail joined with one differing instruction": tail, "a use ahead of its load": ahead, "a load ahead of a store": order}


def plant(check, times, seed=1, say=print):
    image, chance = check.b.image, random.Random(seed)
    image.words = list(image.words)
    image.word_at = lambda pc: (image.words[pc >> 2] & 0xFFC003FF if pc in image.ties else image.words[pc >> 2], image.ties.get(pc))
    heads, rows = set(image.heads()), collections.defaultdict(list)
    for i, w in enumerate(image.words):
        if w == 0xD65F03C0: rows[w].append(4 * i)
    seen_all = missed = 0
    base, refused = check.held(), dict(check.refused)

    def anywhere(how):
        for _ in range(400000):
            at = 4 * chance.randrange(len(image.words) - 8)
            number = image.starts[image.whose(at)]
            if number in check.found or number in check.alike_words or image.names[number].startswith("l_dream."): continue
            made = how(image, at, None or 4 * len(image.words), heads, rows)
            if made: yield at, made

    for name, ways in [*((name, anywhere(how)) for name, how in KINDS.items()), ("a wrong place to return to", elsewhere(image, set(image.steady)))]:
        found = 0
        for at, made in ways:
            if found == times: break
            number = image.starts[image.whose(at)]
            changes, text = made
            was = {pc: image.words[pc >> 2] for pc in changes}
            if any(was[pc] == w for pc, w in changes.items()): continue
            for pc, w in changes.items(): image.words[pc >> 2] = w
            steady = number in image.steady
            for side in (check.a, check.b): side.image.steady.discard(number)
            check.b.done.clear(); check.likes.clear()
            check.again = {number}
            seen = not check.fix(set(check.found))
            while not seen and check.widen(): seen = len(check.refused) > len(refused)
            reached = seen or not check.b.done.keys().isdisjoint(changes)
            found += reached
            seen_all, missed = seen_all + seen, missed + (reached and not seen)
            if seen:
                first = next((n for n in check.found if n not in base[1]), None)
                why = check.found[first][1] if first is not None else "what a function called through a pointer is given or gives differs"
                if first is None: first = number
                say(f"found    {name}: {image.names[number]} at {at:x}, {text} -> {image.names[first]}: {why[:150]}")
            elif reached: say(f"NOT SEEN {name}: {image.names[number]} at {at:x}, {text}")
            check.restore(base)
            check.refused = dict(refused)
            base = check.held()
            for pc, w in was.items(): image.words[pc >> 2] = w
            if steady: check.a.image.steady.add(number), image.steady.add(number)
            check.b.done.clear(); check.likes.clear()
        if found < times: say(f"only {found} places for {name}")
    return seen_all, missed
