#!/usr/bin/env python3
import collections, importlib.util, multiprocessing, os, sys

USAGE = """usage: tests/turns.py [--plant BEFORE] OBJECT...
Reads the finished x86-64 objects that tools/settle-elf.py made and tells which ways to a jump of a handler
AMD's processors take for one another, and which jumps on the shortest ways through the handlers cross or end
at a multiple of 32 bytes, where Intel's lose time, both by tools/handler-turns.txt. Fails when one of
the ways costs more than WORST guesses in 1000 instructions or all of them more than ALL, when a loop whose
branch goes now one way and now another leaves the same history both times, when the code may begin anywhere
but at a multiple of 512, when the jumps
that cross, each counted as often as it is taken, are more than CUT, when more than STALE of the list is about
handlers that have more or fewer jumps by now, or when handlers that stand anyhow would pass. With --plant
the tool then makes the object BEFORE anew with each of its rules left out or turned around, and that has to be found."""

WORST, ALL, STALE, CUT, SEEN = 3.0, 45, 0.1, 32, 512
PLANTED = {"LOST": (0.0, "AMD's processors take ways for one another"), "BREAK": (0.0, "often taken jumps cross 32 bytes"), "UNSEEN": (-60.0, "two ways through a loop look alike to AMD's processors"), "REACH": (0, "the code may begin where bit 8 of its places changes")}
sys.dont_write_bytecode = True
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../tools/handler-turns.py")
spec = importlib.util.spec_from_file_location("turns", path)
turns = importlib.util.module_from_spec(spec)
spec.loader.exec_module(turns)


def alike(rows, ends):
    out = []
    for lost, pairs in rows:
        both = [(ends.get(a), ends.get(b)) for a, b in pairs]
        if all(None in pair or pair[0] == pair[1] for pair in both): out.append((lost, pairs))
    return out


def judged(rows, ends):
    found = alike(rows, ends)
    total, worst = sum(lost for lost, _ in found), max((lost for lost, _ in found), default=0)
    return total, worst, found


def ways(obj, taken):
    code, ties = obj.bodies[obj.text], obj.ties()
    traps = {at: ("trap",) + what for _, rows in obj.trap_table()[2] for at, what in rows}
    kept = turns.settle
    for start in obj.order[1:]:
        name, end, at, items, after = kept.plain_name(obj.starts[start][1]), start + obj.starts[start][0], start, {}, {}
        if name not in taken: continue
        while at < end:
            stop, items[at] = kept.read_item(code, at, end, ties, traps)
            after[at], at = stop, stop
        before, came, front = dict(zip(after.values(), after)), {start: None}, [start]
        for at in front:
            goals = [after[at]] if items[at].kind not in kept.ENDS else []
            if items[at].kind in (kept.BRANCH, kept.JUMP) and items[at].aim in items: goals.append(items[at].aim)
            for goal in goals:
                if goal in items and goal not in came:
                    came[goal] = at
                    front.append(goal)
        for at, often in zip((at for at in items if items[at].kind == kept.AWAY), taken[name]):
            while at in came:
                if items[at].kind not in (kept.PLAIN, kept.PLACE, kept.TRAP):
                    last = before.get(at)
                    joined = items[at].kind == kept.BRANCH and came[at] == last and last is not None and items[last].kind == kept.PLAIN and kept.fuses(code[last:at])
                    yield name, last if joined else at, after[at], often
                at = came[at]


def across(jumps, by=0):
    out = collections.Counter()
    for name, start, end, often in jumps:
        if (start + by) // 32 != (end + by) // 32: out[name] += often
    return out


def blind(loops, prints):
    return [(lost, one, two) for lost, one, two in loops if all(jump in prints for way in (one, two) for jump in way) and turns.settle.unseen(*([prints[jump] for jump in way] for way in (one, two)))]


def verdict(obj, taken, rows, loops):
    sizes, numbers, jumps_at = turns.branches(obj, set(taken))
    ends = {numbers[at]: at + sizes[at] - 1 >> 2 & 3 for at in numbers}
    total, worst, found = judged(rows, ends)
    found_now = collections.Counter(name for name, _ in ends)
    gone = [name for name, jumps in taken.items() if found_now[name] != len(jumps)]
    weight = sum(lost for lost, pairs in rows if any(name in gone for pair in pairs for name, _ in pair)) / sum(lost for lost, _ in rows)
    prints = {jumps_at[at]: turns.settle.print_of(at + sizes[at] - 1) for at in jumps_at}
    unseen = blind(loops, prints)
    jumps = list(ways(obj, taken))
    cut = across(jumps)
    bad = [why for why, wrong in (
        ("AMD's processors take ways for one another", worst > WORST or total > ALL),
        ("two ways through a loop look alike to AMD's processors", unseen),
        ("the code may begin where bit 8 of its places changes", obj.sections[obj.text][8] % SEEN),
        ("often taken jumps cross 32 bytes", sum(cut.values()) > CUT),
        ("the list is older than the handlers, tools/handler-turns.py writes it anew", weight > STALE),
        ("jumps that all end alike would pass", judged(rows, dict.fromkeys(ends, 0))[1] <= WORST),
        ("loops of jumps that all end alike would pass", len(blind(loops, dict.fromkeys(prints, 0))) < len(loops) * (1 - STALE)),
        ("handlers half a block further on would pass", sum(across(jumps, 16).values()) <= CUT)) if wrong]
    said = f"{total:.1f} of {sum(lost for lost, _ in rows):.1f} guesses lost, {worst:.1f} at one place, {len(unseen)} of {len(loops)} loops seen as one way, {sum(cut.values()):.1f} of {sum(often for *_, often in jumps):.1f} jumps cross 32 bytes, {len(gone)} of {len(taken)} handlers with other jumps than the list knows, {weight * 100:.0f} % of it"
    return bad, said, found, cut, gone, unseen


def planted(job):
    name, mistake = job
    with open(name, "rb") as f: obj = turns.settle.Object(f.read())
    setattr(turns.settle, mistake, PLANTED[mistake][0])
    bad, said, *_ = verdict(turns.settle.Object(turns.settle.write(obj, turns.settle.settle(obj, False), False)), *turns.settle.read_ways())
    return mistake, bad, said


def main():
    names, before = sys.argv[1:], None
    if names[:1] == ["--plant"]: before, names = names[1:2], names[2:]
    if not names or names[0].startswith("-"): sys.exit(USAGE)
    (taken, rows, loops), failed = turns.settle.read_ways(), False
    for name in names:
        with open(name, "rb") as f: obj = turns.settle.Object(f.read())
        bad, said, found, cut, gone, unseen = verdict(obj, taken, rows, loops)
        failed |= bool(bad)
        print(f"{'FAILED' if bad else 'ok'} {name}: {said}" + "".join(f"\n  {why}" for why in bad))
        if bad:
            for lost, pairs in sorted(found, key=lambda row: -row[0])[:8]: print(f"  {lost:.2f} lost: " + ", ".join(f"{a}.{i} {b}.{j}" for (a, i), (b, j) in pairs))
            for lost, one, two in unseen[:8]: print(f"  {lost:.1f} as one: " + " or ".join(" ".join(f"{name}.{i}" for name, i in way) for way in (one, two)))
            for name, often in cut.most_common(8): print(f"  {often:.1f} cross: {name}")
            if gone: print("  other jumps:", ", ".join(gone[:8]))
    if before:
        with multiprocessing.Pool(len(PLANTED)) as pool: results = pool.map(planted, [(before[0], mistake) for mistake in PLANTED], 1)
        for mistake, bad, said in results:
            found = PLANTED[mistake][1] in bad
            failed |= not found
            print(f"{'found' if found else 'MISSED'} {mistake} at {PLANTED[mistake][0]}: {said}")
    sys.exit(failed)


if __name__ == "__main__": main()
