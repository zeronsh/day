#!/usr/bin/env python3
import collections, importlib.util, multiprocessing, os, random, resource, struct, subprocess, sys, tempfile

USAGE = """usage: tools/handler-turns.py OBJECT PROGRAM FILE.js...
Writes tools/handler-turns.txt for tools/settle-elf.py on x86-64 Linux. OBJECT is what that tool made of
Dream's object, PROGRAM is linked with it and keeps its symbols. Every file is run for a moment, then again in
single steps in sixteen windows. For every handler it notes
how often its jumps are taken in 1000 instructions of the program that needs it most. Two ways of eight taken branches to the same jump that go on
differently become a line: the guesses in 1000 instructions that are lost if the processor takes one for the
other, and the pairs of jumps of handlers in which they differ. Short loops through handlers that go now one way and
now another become lines too, if one handler decides that by a branch: how often in 1000 instructions, and all jumps each of the two ways takes."""

HERE = os.path.dirname(os.path.abspath(__file__))
BACK, STEPS, WINDOWS, MOST, LEAST, KEPT, SELDOM = 8, 12000, 16, 60, 0.05, 0.01, 0.5
LONGEST, LOOPS, OFTEN = 24, 8, 0.3
WINDOW_ENDS = 0xFFFFFFFE
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("settle", os.path.join(HERE, "settle-elf.py"))
settle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(settle)


def branches(obj, listed):
    code, ties, sizes, numbers, jumps = obj.bodies[obj.text], obj.ties(), {}, {}, {}
    traps = {at: ("trap",) + what for _, rows in obj.trap_table()[2] for at, what in rows}
    for start in obj.order[1:]:
        name, at, count, all_of = settle.plain_name(obj.starts[start][1]), start, 0, 0
        while at < start + obj.starts[start][0]:
            stop, item = settle.read_item(code, at, start + obj.starts[start][0], ties, traps)
            if item.kind in (settle.BRANCH, settle.JUMP, settle.CALL, settle.RET, settle.AWAY) or code[at] == 0xFF: sizes[at] = stop - at
            if settle.is_jump(item):
                if name in listed: jumps[at] = name, all_of
                all_of += 1
            if item.kind == settle.AWAY:
                if name in listed: numbers[at] = name, count
                count += 1
            at = stop
    return sizes, numbers, jumps


def turns(job):
    path, program, steps, base, sizes, numbers, jumps = job
    clock = lambda: sum(resource.getrusage(resource.RUSAGE_CHILDREN)[:2])
    before = clock()
    subprocess.run([program, path], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    spent = clock() - before
    with tempfile.NamedTemporaryFile() as out:
        subprocess.run([steps, out.name, str(STEPS), str(int(spent * 1e6 / (WINDOWS + 1))), str(WINDOWS), program, path], check=True)
        data = out.read()
    places = struct.unpack(f"<{len(data) // 4}I", data)
    came, seen, often_left, last, rounds = [], collections.defaultdict(list), collections.Counter(), {}, collections.defaultdict(list)
    for here, there in zip(places, places[1:]):
        if here == WINDOW_ENDS: came, last = [], {}
        at = here - base
        if at not in sizes or there in (here + sizes[at], WINDOW_ENDS): continue
        if at in numbers: often_left[numbers[at]] += 1000 / len(places)
        if at in numbers and len(came) >= BACK: seen[at].append((tuple(came[:-BACK - 1:-1]), there))
        came.append(at)
        if at in numbers:
            if at in last and len(came) - last[at] <= LONGEST: rounds[at].append(tuple(came[last[at]:]))
            last[at] = len(came)
    found, changes = collections.Counter(), lambda goals: sum(a != b for a, b in zip(goals, goals[1:]))
    for ways in seen.values():
        if len({goal for _, goal in ways}) < 2: continue
        often = [way for way, n in collections.Counter(way for way, _ in ways).most_common(MOST) if n * 1000 >= LEAST * len(places)]
        alone = {way: changes([goal for one, goal in ways if one == way]) for way in often}
        for i, a in enumerate(often):
            for b in often[i + 1:]:
                lost = 1000 * (changes([goal for one, goal in ways if one in (a, b)]) - alone[a] - alone[b]) / len(places)
                if lost >= LEAST: found[frozenset(tuple(sorted((numbers[x], numbers[y]))) for x, y in zip(a, b) if x != y and x in numbers and y in numbers)] += lost
    loops = {}
    for ways in rounds.values():
        often = [(way, n) for way, n in collections.Counter(ways).most_common(LOOPS) if n * 1000 >= OFTEN * len(places) and all(at in jumps for at in way)]
        for i, (a, n) in enumerate(often):
            for b, m in often[i + 1:]:
                lost = 1000 * min(m, changes([way for way in ways if way in (a, b)])) / len(places)
                same = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), None)
                if same is None or jumps[a[same]][0] != jumps[b[same]][0]: continue
                if lost < OFTEN or all(settle.unseen(*([chance[at] for at in way] for way in (a, b))) for chance in [collections.defaultdict(lambda: random.randrange(32)) for _ in range(8)]): continue
                key = tuple(sorted(tuple(jumps[at] for at in way[same:] + way[:same]) for way in (a, b)))
                loops[key] = max(loops.get(key, 0), lost)
    return found, often_left, loops


def main():
    if len(sys.argv) < 4 or sys.argv[1].startswith("-"): sys.exit(USAGE)
    with open(sys.argv[1], "rb") as f: obj = settle.Object(f.read())
    program = os.path.abspath(sys.argv[2])
    with open(settle.HEAT) as f: order = [name for name in f.read().split("\n\n")[0].split("\n") if not settle.NUMBERED.search(name)]
    sizes, numbers, jumps = branches(obj, set(order))
    symbols = {line.split()[2]: int(line.split()[0], 16) for line in subprocess.run(["nm", program], capture_output=True, text=True, check=True).stdout.split("\n") if len(line.split()) == 3}
    start = next(at for at in obj.order[1:] if obj.starts[at][1] in symbols and settle.plain_name(obj.starts[at][1]) in order)
    base = symbols[obj.starts[start][1]] - start
    with tempfile.TemporaryDirectory() as work:
        steps = os.path.join(work, "steps")
        subprocess.run([os.environ.get("CC", "cc"), "-O2", "-o", steps, os.path.join(HERE, "steps.c")], check=True)
        with multiprocessing.Pool(max(1, os.cpu_count() - 1)) as pool: runs = pool.map(turns, [(path, program, steps, base, sizes, numbers, jumps) for path in sys.argv[3:]], 1)
    found, most, loops = sum((found for found, *_ in runs), collections.Counter()), {}, {}
    ended = {name for name, _ in numbers.values()}
    for *_, some in runs:
        for ways, lost in some.items():
            if all(name in ended for way in ways for name, _ in way): loops[ways] = max(loops.get(ways, 0), lost)
    for _, often, _ in runs:
        for name in {name for name, _ in often}: most[name] = max(most.get(name, [0]), [often[jump] for jump in sorted(numbers.values()) if jump[0] == name], key=sum)
    for name in {name for ways in loops for way in ways for name, _ in way} - most.keys(): most[name] = [0.0 for jump in numbers.values() if jump[0] == name]
    rows = [(lost, pairs) for pairs, lost in found.items() if pairs and lost / 4 ** len(pairs) >= KEPT]
    used = {name for _, pairs in rows for pair in pairs for name, _ in pair} | {name for name in most if sum(most[name]) >= SELDOM} | {name for ways in loops for way in ways for name, _ in way}
    seat = {name: i for i, name in enumerate(name for name in order if name in used)}
    lines = sorted((-round(lost, 2), " ".join(sorted("-".join(f"{seat[name]}.{i}" for name, i in pair) for pair in pairs))) for lost, pairs in rows)
    with open(settle.WAYS, "w") as f: f.write("".join(f"{'/'.join(f'{often:.1f}' for often in most[name])} {name}\n" for name in seat) + "\n" + "".join(f"{-lost:.2f} {pairs}\n" for lost, pairs in lines) + "\n" + "".join(sorted((f"{lost:.1f} | " + " | ".join(" ".join(f"{seat[name]}.{i}" for name, i in way) for way in ways) + "\n" for ways, lost in loops.items()), key=lambda line: (-float(line.split()[0]), line))))
    print(f"{len(rows)} of {len(found)} differences, {len(loops)} loops, {len(seat)} handlers")


if __name__ == "__main__": main()
