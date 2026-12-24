#!/usr/bin/env python3
import bisect, collections, os, re, struct, sys

USAGE = """usage: tools/place-handlers.py OBJECT [OUTPUT]
Orders and pads the instruction handlers of an arm64 Mach-O object made by Dream, and lets each of
them jump without the copy of the target and the extra addition that the compiler leaves behind. Apple cores tell loads apart by a
hash of their address when they predict which store a load waits for, so two handlers whose loads
share a hash slow each other down. The handlers in tools/dream-handler-heat.txt come first, as many as fit
in the first page of the program, and no two handlers of a page clash. The start address moves pages
at random, so clashes between pages are made as unlikely as the padding allows.
Prints what it did; without OUTPUT the object stays as it is."""

PAGE, BASE, ALIGN = 16384, 2048, 9
NEAR, AHEAD = 64, 8
CLASH, CROWD = (float(os.environ.get(k, d)) for k, d in (("CLASH", "20"), ("CROWD", "0.05")))
PAD_COST, TURN_COST = 1e-4, 1e-4
UNSIGNED, ADDEND, NOP = 0, 10, 0xD503201F
HEAT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dream-handler-heat.txt")
KIND = {"plain": 0xC0, "scaled": 0}


def signed(value, bits):
    return value - (1 << bits) if value >> (bits - 1) else value


def load_kind(w):
    if w & 0x3B200C00 == 0x38200800:
        vector, opc = w >> 26 & 1, w >> 22 & 3
        if not (opc & 1 if vector else opc and w >> 30 != 3 or opc == 1): return None
        return "scaled" if w >> 12 & 1 else "plain"
    if w & 0x3B000000 == 0x39000000 or w & 0x3B200000 == 0x38000000:
        vector, opc = w >> 26 & 1, w >> 22 & 3
        return "plain" if (opc & 1 if vector else opc and w >> 30 != 3 or opc == 1) else None
    if w & 0x3B000000 == 0x18000000: return "plain"
    if w & 0x3A000000 == 0x28000000 or w & 0x3F000000 == 0x08000000 or w & 0xBE000000 == 0x0C000000:
        return "plain" if w >> 22 & 1 else None
    return None


def dispatches(words):
    for at, w in enumerate(words):
        if w & 0xFFFFFC1F != 0xD61F0000: continue
        target = w >> 5 & 31
        if at and words[at - 1] & 0xFFE0FFFF == 0xAA0003E0 | target: target = words[at - 1] >> 16 & 31
        for l in words[max(0, at - 16):at]:
            if l & 0xFFE0FC00 == 0xF8607800 and l & 31 == target: return True
    return False


def tighten(words):
    out = list(words)
    for i in range(4, len(out) - 1):
        if out[i + 1] != 0xD61F0200 or out[i] & 0xFFE0FFFF != 0xAA0003F0: continue
        target = out[i] >> 16 & 31
        jump = 0xD61F0000 | target << 5
        step, table, mask, load = out[i - 1], out[i - 2], out[i - 3], out[i - 4]
        whole = step & 0xFFC003FF == 0x91000294 and load == 0xF9400293 and mask & 0xFFFFFFE0 in (0x92401E60, 0x92402660) and table & 0xFFE0FC1F == 0xF8607800 | target
        if whole and step >> 10 & 0xFFF == 8:
            out[i - 4], out[i - 1], out[i], out[i + 1] = 0xF8408693, jump, NOP, NOP
        else: out[i], out[i + 1] = jump, NOP
    return out


def reaching(w, distance):
    q = distance >> 2
    if w & 0x7C000000 == 0x14000000: return w & 0xFC000000 | q & 0x3FFFFFF
    if (w & 0xFF000010 == 0x54000000 or w & 0x7E000000 == 0x34000000) and -(1 << 18) <= q < 1 << 18: return w & ~(0x7FFFF << 5) | (q & 0x7FFFF) << 5
    if w & 0x7E000000 == 0x36000000 and -(1 << 13) <= q < 1 << 13: return w & ~(0x3FFF << 5) | (q & 0x3FFF) << 5
    if w & 0x9F000000 == 0x10000000: return w & 0x9F00001F | (distance & 3) << 29 | (q & 0x7FFFF) << 5
    sys.exit(f"{w:#x} cannot reach {distance}")


def branch_target(w, at):
    if w & 0x7C000000 == 0x14000000: return at + 4 * signed(w & 0x3FFFFFF, 26)
    if w & 0xFF000010 == 0x54000000 or w & 0x7E000000 == 0x34000000 or w & 0x3B000000 == 0x18000000: return at + 4 * signed(w >> 5 & 0x7FFFF, 19)
    if w & 0x7E000000 == 0x36000000: return at + 4 * signed(w >> 5 & 0x3FFF, 14)
    if w & 0x9F000000 == 0x10000000: return at + signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21)
    return None


def page_masks(p, q):
    seen = collections.Counter(((p + s ^ q + s) << 5) & 0xFFF for s in range(128))
    return [(m, n / 128) for m, n in seen.items() if n > 1]


def read_heat():
    with open(HEAT) as f: names, programs = f.read().strip().split("\n\n")
    names, together = names.split("\n"), collections.defaultdict(dict)
    for line in programs.split("\n"):
        shares = [tuple(map(int, pair.split(":"))) for pair in line.split()[1:]]
        for a, x in shares:
            for b, y in shares: together[a][b] = together[a].get(b, 0.0) + x * y / 1e6
    return {name: i for i, name in enumerate(names)}, together


def swapped(words):
    out = list(words)
    for i in range(len(out)):
        if out[i] != 0xF9400A93 or i < 9: continue
        if any(stream(out[j]) for j in (i - 8,)) and out[i - 1] & 0xFFE00C00 == 0xF8200800: out[i - 1], out[i] = out[i], out[i - 1]
    return out


def stream(w): return w & 0xFFC003E0 == 0xF9400280 or w & 0xFFE00FE0 == 0xF8400680


def plan(words, names, starts, size):
    ends, pages = dict(zip(starts, starts[1:] + [size])), collections.defaultdict(lambda: collections.defaultdict(list))
    body = lambda start: words[start // 4:ends[start] // 4]
    rank, together = read_heat()
    handlers = [s for s in starts if dispatches(body(s))]
    known = {rank[names[s]]: s for s in handlers if names.get(s) in rank}
    loads = {s: [(i, KIND[k], k == "scaled") for i, k in enumerate(map(load_kind, body(s))) if k] for s in handlers}
    lanes = {s: [i for i, w in enumerate(body(s)[:48]) if stream(w)] for s in known.values()}
    number, masks, placed = {s: i for i, s in known.items()}, {}, []
    places, at, left, risk, crowd = [], BASE, 0, 0.0, 0.0

    def cost(start, here):
        me, same, across = together[number[start]] if start in number else {}, 0, 0.0
        for i, kind, scaled in loads[start]:
            page, word = here + 4 * i >> 14, (here >> 2) + i & 0xFFF ^ kind
            for _, _, hot in pages[page].get(word, ()): same += 1
            if not me: continue
            for q in list(pages):
                if q == page: continue
                if (page, q) not in masks: masks[page, q] = page_masks(page, q)
                table = pages[q]
                for m, p in masks[page, q]:
                    for other, other_scaled, hot in table.get(word ^ m, ()):
                        if scaled or other_scaled: across += p * me.get(other, 0.0)
        return same, across

    def crowding(start, here):
        me, total = together[number[start]], 0.0
        mine = [(here >> 2) + i & 7 for i in lanes[start]]
        for other, theirs in placed:
            if other in me:
                total += me[other] * sum(mine.count(lane) * n for lane, n in theirs)
        return total

    def put(start, pad):
        nonlocal at
        at += pad
        mine = number.get(start, -1)
        for i, kind, scaled in loads.get(start, ()): pages[at + 4 * i >> 14][(at >> 2) + i & 0xFFF ^ kind].append((mine, scaled, mine >= 0))
        if start in number: placed.append((mine, list(collections.Counter((at >> 2) + i & 7 for i in lanes[start]).items())))
        places.append((start, ends[start], at - BASE))
        at += ends[start] - start

    waiting = [known[i] for i in sorted(known)]
    while waiting:
        best = None
        for turn, start in enumerate(waiting[:AHEAD]):
            for pad in range(0, NEAR, 4):
                same, across = cost(start, at + pad)
                crowded = crowding(start, at + pad)
                key = (same, across * CLASH + crowded * CROWD + pad * PAD_COST + turn * TURN_COST, turn, pad, across, crowded)
                if best is None or key < best: best = key
        same, _, turn, pad, across, crowded = best
        left, risk, crowd = left + same, risk + across, crowd + crowded
        put(waiting.pop(turn), pad)
    first = sum(at + BASE + e - s <= PAGE for s, e, at in places)
    chosen = set(known.values())
    for start in starts:
        if start in chosen: continue
        pad = 0
        if start in loads:
            same, pad = min((cost(start, at + pad)[0], pad) for pad in range(0, NEAR, 4))
            left += same
        put(start, pad)
    return places, {"handlers": len(handlers), "listed": f"{len(known)}/{len(rank)}", "in the first page": first, "clashes left": left, "between pages": round(risk, 4), "crowding": round(crowd, 2)}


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


def space(data):
    data = bytearray(data)
    magic, cpu, _, kind, count, _, _, _ = struct.unpack_from("<8I", data)
    if (magic, cpu, kind) != (0xFEEDFACF, 0x100000C, 1): sys.exit("not an arm64 Mach-O object")
    at, sections, commands = 32, [], {}
    for _ in range(count):
        command, length = struct.unpack_from("<2I", data, at)
        commands[command] = at
        if command == 0x19:
            sections = [at + 72 + 80 * i for i in range(struct.unpack_from("<I", data, at + 64)[0])]
        at += length
    names = [bytes(data[s:s + 16]).rstrip(b"\0") for s in sections]
    text = sections[0]
    if names[0] != b"__text": sys.exit("the first section is not __text")
    address, size, offset, _, reloff, nreloc = struct.unpack_from("<2Q4I", data, text + 32)
    if address or size % 4: sys.exit("unexpected layout of __text")
    words = swapped(tighten(struct.unpack_from(f"<{size // 4}I", data, offset)))
    symoff, nsyms, stroff, strsize = struct.unpack_from("<4I", data, commands[2] + 8)
    symbols = [struct.unpack_from("<IBBHQ", data, symoff + 16 * i) for i in range(nsyms)]
    starts = sorted({0} | {s[4] for s in symbols if s[1] & 0xE == 0xE and s[2] == 1})
    text_of = lambda n: bytes(data[stroff + n:data.index(0, stroff + n)]).decode()
    names = {s[4]: re.sub(r"\.link$", "", text_of(s[0])).replace(",_", ", ") for s in symbols if s[1] & 0xE == 0xE and s[2] == 1 and s[4] < size}
    places, stats = plan(words, names, starts, size)
    total = places[-1][2] + places[-1][1] - places[-1][0] - size + 63 & ~63
    stats["padding"] = total
    target_of = {start: at for start, _, at in places}

    def moved(a):
        if a >= size: return a + total
        start = starts[bisect.bisect_right(starts, a) - 1]
        return target_of[start] + a - start

    relocated = {struct.unpack_from("<i", data, reloff + 8 * i)[0] for i in range(nreloc)}
    begins = set(starts)
    for i, w in enumerate(words):
        target = branch_target(w, 4 * i)
        if target in begins and 4 * i not in relocated: words[i] = reaching(w, moved(target) - moved(4 * i))
    struct.pack_into(f"<{size // 4}I", data, offset, *words)
    body, copied = bytearray(), 0
    for start, end, place in places:
        body += bytes(place - len(body)) + data[offset + start:offset + end]
    body += bytes(size + total - len(body))

    for index, s in enumerate(sections):
        where, length, start, _, relocs, n = struct.unpack_from("<2Q4I", data, s + 32)
        for r in range(relocs, relocs + 8 * n, 8):
            a, info = struct.unpack_from("<iI", data, r)
            kind, extern = info >> 28, info >> 27 & 1
            if index == 0: struct.pack_into("<i", data, r, moved(a))
            if extern or kind == ADDEND: continue
            if index == 0 or kind != UNSIGNED or info >> 25 & 3 != 3: sys.exit(f"unexpected relocation in {names[index].decode()}")
            value, = struct.unpack_from("<Q", data, start + a)
            struct.pack_into("<Q", data, start + a, moved(value))
        if index: struct.pack_into("<Q", data, s + 32, where + total)
        else:
            struct.pack_into("<Q", data, s + 40, size + total)
            struct.pack_into("<I", data, s + 52, ALIGN)
        if index and start: struct.pack_into("<I", data, s + 48, start + total)
        if n: struct.pack_into("<I", data, s + 56, relocs + total)
    for i, (name, kind, section, flags, value) in enumerate(symbols):
        if kind & 0xE == 0xE: struct.pack_into("<Q", data, symoff + 16 * i + 8, moved(value))
    segment = commands[0x19]
    for field in (32, 48):
        struct.pack_into("<Q", data, segment + field, struct.unpack_from("<Q", data, segment + field)[0] + total)
    grown, hints_end = 0, 0
    if 0x2E in commands:
        start, length = struct.unpack_from("<2I", data, commands[0x2E] + 8)
        out, p, hints_end = bytearray(), start, start + length
        while p < hints_end and data[p]:
            kind, p = uleb(data, p)
            n, p = uleb(data, p)
            out += put_uleb(kind) + put_uleb(n)
            for _ in range(n):
                a, p = uleb(data, p)
                out += put_uleb(moved(a))
        out += bytes(max(-len(out) % 8, length - len(out)))
        grown = len(out) - length
        data[start:hints_end] = out
        struct.pack_into("<2I", data, commands[0x2E] + 8, start + total, len(out))
    if 0x29 in commands:
        start, length = struct.unpack_from("<2I", data, commands[0x29] + 8)
        if length: sys.exit("data in code")
        struct.pack_into("<I", data, commands[0x29] + 8, start + total + (grown if start >= hints_end else 0))
    for field, start in ((8, symoff), (16, stroff)):
        struct.pack_into("<I", data, commands[2] + field, start + total + (grown if start >= hints_end else 0))
    data[offset:offset + size] = body
    return data, stats


if len(sys.argv) not in (2, 3): sys.exit(USAGE)
with open(sys.argv[1], "rb") as f: result, found = space(f.read())
if len(sys.argv) == 3:
    with open(sys.argv[2], "wb") as f: f.write(result)
print(", ".join(f"{k} {v}" for k, v in found.items()))
if not found["handlers"]: sys.exit("no handlers found")
