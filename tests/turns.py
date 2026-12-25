#!/usr/bin/env python3
import collections, importlib.util, os, sys

USAGE = """usage: tests/turns.py OBJECT...
Reads the finished x86-64 objects that tools/settle-elf.py made and tells which ways to a jump of a handler
AMD's processors take for one another, by tools/dream-handler-turns.txt. Fails when one of them costs more than
WORST guesses in 1000 instructions or all of them more than ALL, when more than STALE of the list is about
handlers that have more or fewer jumps by now, or when jumps that all end alike would pass."""

WORST, ALL, STALE = 3.0, 45, 0.1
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


def main():
    if len(sys.argv) < 2 or sys.argv[1].startswith("-"): sys.exit(USAGE)
    (taken, rows), failed = turns.settle.read_ways(), False
    for name in sys.argv[1:]:
        with open(name, "rb") as f: obj = turns.settle.Object(f.read())
        sizes, numbers = turns.branches(obj, set(taken))
        ends = {numbers[at]: at + sizes[at] - 1 >> 2 & 3 for at in numbers}
        total, worst, found = judged(rows, ends)
        found_now = collections.Counter(name for name, _ in ends)
        gone = [name for name, jumps in taken.items() if found_now[name] != len(jumps)]
        weight = sum(lost for lost, pairs in rows if any(name in gone for pair in pairs for name, _ in pair)) / sum(lost for lost, _ in rows)
        blind = judged(rows, dict.fromkeys(ends, 0))[1] <= WORST
        bad = worst > WORST or total > ALL or weight > STALE or blind
        failed |= bad
        print(f"{'FAILED' if bad else 'ok'} {name}: {total:.1f} of {sum(lost for lost, _ in rows):.1f} guesses lost, {worst:.1f} at one place, {len(gone)} of {len(taken)} handlers with other jumps than the list knows, {weight * 100:.0f} % of it" + (", jumps that end alike would pass" if blind else ""))
        if bad:
            for lost, pairs in sorted(found, key=lambda row: -row[0])[:8]: print(f"  {lost:.2f} " + ", ".join(f"{a}.{i} {b}.{j}" for (a, i), (b, j) in pairs))
            if gone: print("  other jumps:", ", ".join(gone[:8]), "- tools/handler-turns.py writes the list anew")
    sys.exit(failed)


if __name__ == "__main__": main()
