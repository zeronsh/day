#!/usr/bin/env python3
import importlib.util, multiprocessing, os, random, struct, sys

USAGE = """usage: tests/settle-elf.py OBJECT [COUNT] [SEED]
Settles an object with tools/settle-elf.py, damages the result COUNT times in one place, in the code, in
a relocation, in the address of a function or in the table of traps, and fails when the damage is not found."""

sys.dont_write_bytecode = True
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../tools/settle-elf.py")
spec = importlib.util.spec_from_file_location("settle", path)
settle = importlib.util.module_from_spec(spec)
spec.loader.exec_module(settle)


def damaged(made, seed):
    chance, new = random.Random(seed), settle.Object(made)
    text = new.sections[new.text][4]
    kind = ("code", "relocation", "function", "traps", "address")[seed % 5]
    out = bytearray(made)
    if kind == "code":
        filled = {row[0] + i for row in new.relocations[new.text][1] for i in range(4)}
        start = chance.choice(new.order[1:])
        at = text + chance.choice([a for a in range(start, start + new.starts[start][0]) if a not in filled])
        out[at] ^= 1 << chance.randrange(8)
    elif kind == "relocation" or kind == "address":
        index, rows = new.relocations[new.text if kind == "relocation" else next(new.names.index(name) for name in (".rodata", ".rodata.wide", ".data.rel.ro") if name in new.names and new.names.index(name) in new.relocations)]
        at = new.sections[index][4] + 24 * chance.randrange(len(rows))
        place = chance.choice((0, 16))
        value, = struct.unpack_from("<q", out, at + place)
        struct.pack_into("<q", out, at + place, value + chance.choice((8, 16, 64, 1)))
    elif kind == "function":
        at = new.sections[new.table][4] + 24 * chance.choice([i for i, s in enumerate(new.symbols) if s[3] == new.text and s[1] & 15 == 2 and new.name(s) != b"shared_ends"])
        value, = struct.unpack_from("<Q", out, at + 8)
        struct.pack_into("<Q", out, at + 8, value + chance.choice((1, 2, 5, 16)))
    else:
        first, names, _ = new.trap_table()
        at = new.sections[new.readonly][4] + chance.randrange(first, names)
        out[at] ^= 1 << chance.randrange(8)
    return kind, bytes(out)


def attempt(job):
    seed, data, made = job
    kind, broken = damaged(made, seed)
    try: settle.same(settle.Object(data), settle.Object(broken))
    except Exception as why: return seed, kind, type(why).__name__ + " " + str(why)
    return seed, kind, None


if __name__ == "__main__":
    if len(sys.argv) < 2: sys.exit(USAGE)
    with open(sys.argv[1], "rb") as f: data = f.read()
    count, seed = (int(sys.argv[i]) if len(sys.argv) > i else d for i, d in ((2, 40), (3, 1)))
    missed, tried, obj = 0, 0, settle.Object(data)
    has_fixed_addresses = any(row[1] == settle.ABS32 for row in obj.relocations[obj.text][1])
    for fixed in (False,) if has_fixed_addresses else (False, True):
        made = settle.write(obj, settle.settle(obj, fixed), fixed)
        settle.same(settle.Object(data), settle.Object(made))
        tried += count // 2
        with multiprocessing.Pool() as pool:
            for n, kind, why in pool.imap_unordered(attempt, [(seed * 1000 + i, data, made) for i in range(count // 2)]):
                if why is None: missed += 1
                if why is None or os.environ.get("SHOW"): print(n, kind, why or "NOT FOUND")
    print(f"settle: {tried - missed} of {tried} damaged objects refused")
    sys.exit(missed > 0)
