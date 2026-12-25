#!/usr/bin/env python3
import bisect, collections, os, re, struct, sys

RULES = """The part of tools/share-tails.py that orders and pads the instruction handlers, and lets each of
them jump without the copy of the target and the extra addition that the compiler leaves behind.
Apple cores tell loads apart by a
hash of their address when they predict which store a load waits for, so two handlers whose loads
share a hash slow each other down. They tell the ways that led to a jump apart by bits 2 to 5 of the jumps
before it, so copies of a handler, which exist to be told apart, never end alike there. The handlers in
tools/dream-handler-heat.txt come first, as many as fit in the first page of the program, and no two
handlers of a page clash. The start address moves pages at random, so clashes between pages are made as
unlikely as the padding allows. A handler that found no good place gives way to colder ones PASSED times."""

PAGE, BASE, ALIGN = 16384, 4096, 12
NEAR, AHEAD, PASSED = 64, 8, 20
CLASH, ALIKE = 20, 0.2
PAD_COST, TURN_COST = 1e-4, 1e-4
NOP = 0xD503201F
NUMBERED = re.compile(r"#\d+")
HEAT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "dream-handler-heat.txt")
KIND = {"plain": 0xC0, "scaled": 0}


def told(name): return name.removesuffix(".link").replace(",_", ", ")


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


def writes(w, register):
    return w & 31 == register and (w & 0xFFC00000 in (0x91000000, 0xD1000000) or w & 0xFF200000 in (0x8B000000, 0x8A200000))


def foretold(w, register):
    return w & 0xFFE0FFFF == 0x8B2052C0 | register


def next_of(pair):
    mask, load = pair
    if mask & 0xFFFFFFE0 not in (0x92401E60, 0x92402660) or load & 0xFFFFFFE0 != 0xF8607AC0 | (mask & 31) << 16: return None
    return 0xAA0003F0 | (load & 31) << 16


def shorter(code, targets):
    used = {r for _, w in code for r in (w & 31, w >> 5 & 31, w >> 16 & 31, w >> 10 & 31 if w & 0x3A000000 == 0x28000000 or w & 0x1F000000 == 0x1B000000 else 31)}
    spare = next((r for r in range(9, 16) if r not in used), None)
    out, i = [], 0
    while i < len(code):
        at, w = code[i]
        window = [c for _, c in code[i:i + 7]]
        plain = lambda n: len(window) >= n and not any(a in targets for a, _ in code[i + 1:i + n])
        if w == 0xD503201F and at not in targets: i += 1; continue
        if plain(4) and spare is not None and (w & 0x7FE0FC1F in (0x2B00001F, 0x6B00001F) or w & 0xFFC0001F in (0x3100001F, 0x7100001F)) and window[1] & 0xFF00001F == 0x54000006:
            other = w ^ 0x20000000
            again = window[2] ^ window[2] & 31
            sums = again == other & ~31 or w & 0x7F000000 == 0x2B000000 and again == other & ~0x1F03E0 & ~31 | (other >> 5 & 31) << 16 | (other >> 16 & 31) << 5
            result, boxed = window[2] & 31, window[3]
            if sums and boxed & 0xFFE0FC1F == 0xAA000000 | result and result in (boxed >> 5 & 31, boxed >> 16 & 31) and boxed >> 5 & 31 != boxed >> 16 & 31:
                boxed = boxed & ~(31 << 5) | spare << 5 if boxed >> 5 & 31 == result else boxed & ~(31 << 16) | spare << 16
                out += [(at, w & ~31 | spare), code[i + 1], (code[i + 3][0], boxed)]
                i += 4
                continue
        if plain(2) and w & 0xFFFFFC00 == 0xD37C7C00 and window[1] == 0x8B0002C0 | (w & 31) << 16 | w & 31:
            out.append((at, 0x8B2052C0 | (w >> 5 & 31) << 16 | w & 31))
            i += 2
            continue
        base = w & 31
        if plain(2) and w & 0xFFE0FC00 == 0x8B000000 and w >> 5 & 31 != 31 and window[1] == 0xF9400000 | base << 5 | base:
            out.append((at, 0xF8606800 | w & 0x1F03FF))
            i += 2
            continue
        if plain(7) and base < 19 and writes(w, base) and window[1] == 0xF9400013 | base << 5 and window[4] == 0x91002014 | base << 5 and window[6] == 0xD61F0200 and next_of(window[2:4]) == window[5] and window[2] & 31 != base:
            out += [(at, w & ~31 | 20), (code[i + 1][0], 0xF8408693), code[i + 2], code[i + 3], (code[i + 6][0], 0xD61F0000 | window[3] << 5 & 0x3E0)]
            i += 7
            continue
        if plain(6) and window[4] & 0xFFE0FFFF == 0xAA0003F0 and window[5] == 0xD61F0200:
            step, target = window[3], window[4] >> 16 & 31
            if window[0] == 0xF9400293 and step == 0x91002294 and next_of(window[1:3]) == window[4]:
                out += [(at, 0xF8408693), code[i + 1], code[i + 2], (code[i + 5][0], 0xD61F0000 | target << 5)]
                i += 6
                continue
        if plain(3) and w & 0xFFE0FFFF == 0xAA0003F0 and window[1] & 0xFFE0FFE0 == 0xAA0003E0 and window[2] == 0xD61F0200:
            target, into, step = w >> 16 & 31, window[1] & 31, len(out) > 3 and out[-1][1] == 0x91002294
            load = -2 if step else -1
            if into == target and window[1] >> 16 & 31 != target and len(out) > 3 and at not in targets and not (step and out[-1][0] in targets) and out[load][1] & 0xFFE00C1F == 0xF8600800 | target:
                out[load] = out[load][0], out[load][1] & ~31 | 16
                if step and out[-4][1] == 0xF9400293 and not {a for a, _ in out[-3:]} & targets:
                    out[-4] = out[-4][0], 0xF8408693
                    out.pop()
                out += code[i + 1:i + 3]
                i += 3
                continue
        if plain(2) and w & 0xFFE0FFFF == 0xAA0003F0 and window[1] == 0xD61F0200:
            out.append((code[i + 1][0], 0xD61F0000 | w >> 11 & 0x3E0))
            i += 2
            continue
        out.append(code[i])
        i += 1
    for j in range(1, len(out)):
        base = out[j][1] >> 5 & 31
        if out[j][1] != 0x91002014 | base << 5 or base > 17: continue
        load = next((n for n in range(j - 1, max(0, j - 12), -1) if out[n][1] == 0xF9400013 | base << 5), 0)
        if not load or not writes(out[load - 1][1], base) and not foretold(out[load - 1][1], base): continue
        if any(a in targets for a, _ in out[load:j + 1]) or any(r in (base, 20) for _, w in out[load + 1:j] for r in (w & 31, w >> 5 & 31, w >> 10 & 31, w >> 16 & 31)): continue
        if not any(w & 0xFFFFFC1F == 0xD61F0000 for _, w in out[j + 1:j + 2]): continue
        out[load - 1], out[load] = (out[load - 1][0], out[load - 1][1] & ~31 | 20), (out[load][0], 0xF8408693)
        del out[j]
        break
    for j in range(8, len(out) - 1):
        if out[j + 1][1] == 0xF9400A93 and out[j + 1][0] not in targets and out[j][0] not in targets and out[j][1] & 0xFFE00C00 == 0xF8200800 and stream(out[j - 7][1]): out[j], out[j + 1] = out[j + 1], out[j]
    return out


def shorten(words, start, end):
    first, last = start // 4, end // 4
    if any(w & 0x9F000000 == 0x10000000 for w in words[first:last]): return {}, last
    pools = [branch_target(w, 4 * i) // 4 for i, w in enumerate(words[first:last], first) if w & 0x3B000000 == 0x18000000]
    pool = min(pools, default=last)
    if not all(first < p < end // 4 for p in pools): return {}, last
    whole, last = last, pool
    code = [(i, words[i]) for i in range(first, last)]
    inside = {i: branch_target(w, 4 * i) for i, w in code}
    end = 4 * last
    targets = {t // 4 for t in inside.values() if t is not None and start <= t < end}
    code = shorter(code, targets)
    place = {}
    for j, (old, _) in enumerate(code): place[old] = first + j
    for old in range(last - 1, first - 1, -1): place.setdefault(old, place.get(old + 1, first + len(code) - 1))
    for j, (old, w) in enumerate(code):
        t = inside[old]
        if t is not None and w == words[old]:
            t = 4 * place[t // 4] if start <= t < end else t
            w = reaching(w, t - 4 * (first + j))
        code[j] = place[old], w
    words[first:last] = [w for _, w in code] + [NOP] * (last - first - len(code))
    return {4 * old: 4 * new for old, new in place.items() if old != new}, first + len(code) if last == whole else whole


def reaching(w, distance):
    q = distance >> 2
    if w & 0x7C000000 == 0x14000000: return w & 0xFC000000 | q & 0x3FFFFFF
    if (w & 0xFF000010 == 0x54000000 or w & 0x7E000000 == 0x34000000) and -(1 << 18) <= q < 1 << 18: return w & ~(0x7FFFF << 5) | (q & 0x7FFFF) << 5
    if w & 0x3B000000 == 0x18000000: return w & ~(0x7FFFF << 5) | (q & 0x7FFFF) << 5
    if w & 0x7E000000 == 0x36000000 and -(1 << 13) <= q < 1 << 13: return w & ~(0x3FFF << 5) | (q & 0x3FFF) << 5
    if w & 0x9F000000 == 0x10000000: return w & 0x9F00001F | (distance & 3) << 29 | (q & 0x7FFFF) << 5
    sys.exit(f"{w:#x} cannot reach {distance}")


def branch_target(w, at):
    if w & 0x7C000000 == 0x14000000: return at + 4 * signed(w & 0x3FFFFFF, 26)
    if w & 0xFF000010 == 0x54000000 or w & 0x7E000000 == 0x34000000 or w & 0x3B000000 == 0x18000000: return at + 4 * signed(w >> 5 & 0x7FFFF, 19)
    if w & 0x7E000000 == 0x36000000: return at + 4 * signed(w >> 5 & 0x3FFF, 14)
    if w & 0x9F000000 == 0x10000000: return at + signed((w >> 5 & 0x7FFFF) << 2 | w >> 29 & 3, 21)
    return None


def constants(words, start, end):
    at = start // 4
    pool = end // 4
    while at < pool:
        w = words[at]
        target = branch_target(w, 4 * at) if w & 0x3B000000 == 0x18000000 else None
        if target is not None and 4 * at < target < end: pool = min(pool, target // 4)
        at += 1
    return range(pool, end // 4)


def page_masks(p, q):
    seen = collections.Counter(((p + s ^ q + s) << 5) & 0xFFF for s in range(128))
    return [(m, n / 128) for m, n in seen.items() if n > 1]


def read_heat():
    with open(HEAT) as f: names, programs = f.read().strip().split("\n\n")
    rows, heat, together = [], collections.Counter(), collections.defaultdict(dict)
    for line in programs.split("\n"):
        rows.append([(name, int(share)) for name, share in (pair.rsplit(":", 1) for pair in line.split("\t")[1:])])
        for name, share in rows[-1]: heat[name] += share
    order = dict.fromkeys(names.split("\n") + [name for name, _ in heat.most_common()])
    rank = {name: i for i, name in enumerate(order) if not NUMBERED.search(name)}
    for row in rows:
        shares = [(rank[name], share) for name, share in row if name in rank]
        for a, x in shares:
            for b, y in shares: together[a][b] = together[a].get(b, 0.0) + x * y / 1e6
    return rank, together


def stream(w): return w & 0xFFC003E0 == 0xF9400280 or w & 0xFFE00FE0 == 0xF8400680


def plan(words, names, starts, ends):
    pages = collections.defaultdict(lambda: collections.defaultdict(list))
    body = lambda start: words[start // 4:ends[start] // 4]
    rank, together = read_heat()
    handlers = [s for s in starts if dispatches(body(s))]
    known = {rank[names[s]]: s for s in handlers if names.get(s) in rank}
    loads = {s: [(i, KIND[k], k == "scaled") for i, k in enumerate(map(load_kind, body(s))) if k] for s in handlers}
    jumps = {s: [i for i, w in enumerate(body(s)[:48]) if w & 0xFFFFFC1F == 0xD61F0000][:2] for s in known.values()}
    family = {s: re.split(r"\w+>$", names[s])[0] for s in known.values()}
    number, masks, placed = {s: i for i, s in known.items()}, {}, []
    places, at, left, risk, near = [], BASE, 0, 0.0, 0.0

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

    def jumping(start, here):
        return {(here >> 2) + i & 15 for i in jumps[start]}

    def alike(start, here):
        me, mine = together[number[start]], jumping(start, here)
        close = [(other, name) for other, name, theirs in placed if mine & theirs]
        return sum(name == family[start] for _, name in close), sum(me.get(other, 0.0) for other, _ in close)

    def put(start, pad):
        nonlocal at
        at += pad
        mine = number.get(start, -1)
        for i, kind, scaled in loads.get(start, ()): pages[at + 4 * i >> 14][(at >> 2) + i & 0xFFF ^ kind].append((mine, scaled, mine >= 0))
        if start in number: placed.append((mine, family[start], jumping(start, at)))
        places.append((start, ends[start], at - BASE))
        at += ends[start] - start

    waiting = [known[i] for i in sorted(known)]
    passed = collections.Counter()
    while waiting:
        best = None
        for turn, start in enumerate(waiting[:1 if passed[waiting[0]] >= PASSED else AHEAD]):
            for pad in range(0, NEAR, 4):
                same, across = cost(start, at + pad)
                twins, close = alike(start, at + pad)
                key = (same + twins, across * CLASH + close * ALIKE + pad * PAD_COST + turn * TURN_COST, turn, pad, across, close)
                if best is None or key < best: best = key
        same, _, turn, pad, across, close = best
        left, risk, near = left + same, risk + across, near + close
        passed.update(waiting[:turn])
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
    return places, {"handlers": len(handlers), "listed": f"{len(known)}/{len(rank)}", "in the first page": first, "clashes left": left, "between pages": round(risk, 4), "alike": round(near, 4)}


def arranged(words, names, starts, ends, relocated):
    places, stats = plan(words, names, starts, ends)
    size, target_of, begins = 4 * len(words), {start: at for start, _, at in places}, set(starts)
    stats["padding"] = max(places[-1][2] + places[-1][1] - places[-1][0] - size + 63 & ~63, 0)
    still = {i for start in starts for i in constants(words, start, ends[start])}
    for start in starts:
        for at in range(start, ends[start], 4):
            w = words[at // 4]
            if at // 4 in still or at in relocated or w & 0x9F000000 == 0x10000000 or w & 0x3B000000 == 0x18000000: continue
            target = branch_target(w, at)
            home = target if target in begins else 0 if start and w >> 26 == 37 and 0 <= target < ends[0] else None
            if home is not None: words[at // 4] = reaching(w, target_of[home] + target - home - target_of[start] - at + start)
    body = bytearray(size + stats["padding"])
    for start, end, place in places: struct.pack_into(f"<{end - start >> 2}I", body, place, *words[start // 4:end // 4])
    return body, target_of, stats
