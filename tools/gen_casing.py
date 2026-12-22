#!/usr/bin/env python3
import os, sys

ucd, out_path = sys.argv[1], sys.argv[2]

def rows(name):
    for line in open(os.path.join(ucd, name), encoding='utf-8'):
        line = line.split('#')[0].strip()
        if line and not line.startswith('@'):
            yield [f.strip() for f in line.split(';')]

def varint(n):
    parts = [n & 127]
    n >>= 7
    while n:
        parts.append(n & 127 | 128)
        n >>= 7
    return parts[::-1]

def zigzag(n):
    return varint(n * 2 if n >= 0 else -n * 2 - 1)

upper, lower, combining, decomposition = {}, {}, {}, {}
for f in rows('UnicodeData.txt'):
    cp = int(f[0], 16)
    if f[12]:
        upper[cp] = int(f[12], 16)
    if f[13]:
        lower[cp] = int(f[13], 16)
    if f[3] != '0':
        combining[cp] = int(f[3])
    if f[5]:
        parts = f[5].split()
        compat = parts[0].startswith('<')
        decomposition[cp] = (compat, [int(x, 16) for x in parts[compat:]])
special = {int(f[0], 16): [int(x, 16) for x in f[3].split()] for f in rows('SpecialCasing.txt') if len(f) < 6 or not f[4]}
special = {c: m for c, m in special.items() if m != [upper.get(c, c)]}
excluded = set()
for f in rows('DerivedNormalizationProps.txt'):
    if f[1] == 'Full_Composition_Exclusion':
        a, _, b = f[0].partition('..')
        excluded.update(range(int(a, 16), int(b or a, 16) + 1))
del lower[0x130]

def case_runs(m):
    out, used = [], set()
    for c in sorted(m):
        if c in used:
            continue
        best = (0, 0)
        for step in (1, 2):
            n = 1
            while c + n * step in m and c + n * step not in used and m[c + n * step] - (c + n * step) == m[c] - c:
                n += 1
            best = max(best, (n, -step))
        n, step = best[0], -best[1]
        used.update(c + k * step for k in range(n))
        out.append((c, n, step, m[c] - c))
    return out

def lookup(runs, c):
    at = max((i for i, r in enumerate(runs) if r[0] <= c), default=-1)
    for i in range(at, max(-1, at - 4), -1):
        if i >= 0:
            start, n, step, delta = runs[i]
            if (c - start) % step == 0 and (c - start) // step < n:
                return c + delta
    return c

def regexp_upper(c):
    full = special.get(c)
    u = upper.get(c, c)
    return c if full or u > 0xffff or c > 0xffff or (c >= 128 and u < 128) else u

upper_extra = {c: u for c, u in upper.items() if regexp_upper(c) != u and c not in special}
lower_runs, extra_runs = case_runs(lower), case_runs(upper_extra)
for m, runs in ((lower, lower_runs), (upper_extra, extra_runs)):
    for c in m:
        assert lookup(runs, c) == m[c], hex(c)

norm, prev, prev_target, order, at = [], 0, 0, sorted(decomposition), 0
while at < len(order):
    cp = order[at]
    compat, target = decomposition[cp]
    run = 0
    while run < 128 and at + run < len(order) and len(target) == 1 and order[at + run] == prev + 1 + run and at and (
            decomposition[order[at + run]] == (compat, [prev_target + 1 + run])
            and (order[at + run] in excluded) == (order[at - 1] in excluded)
            and decomposition[order[at - 1]][0] == compat and len(decomposition[order[at - 1]][1]) == 1):
        run += 1
    if run:
        norm += [0, run - 1]
        prev, prev_target, at = prev + run, prev_target + run, at + run
        continue
    at += 1
    assert len(target) < 32
    norm += varint(cp - prev) + [len(target) | compat << 5 | (cp in excluded) << 6]
    for t in target:
        norm += zigzag(t - prev_target)
        prev_target = t
    prev = cp
ccc, prev = [], 0
keys = sorted(combining)
i = 0
while i < len(keys):
    j = i
    while j + 1 < len(keys) and keys[j + 1] == keys[j] + 1 and combining[keys[j + 1]] == combining[keys[i]]:
        j += 1
    ccc += varint(keys[i] - prev) + varint(j - i) + [combining[keys[i]]]
    prev = keys[j]
    i = j + 1

out = ['package day', '',
       'Case_Special :: struct { from: u16, to: [3]u16 }',
       'NORM_ENTRIES :: %d' % len(decomposition),
       'NORM_UNITS :: %d' % sum(len(t) for _, t in decomposition.values()),
       'NORM_PAIRS :: %d' % sum(1 for c, (k, t) in decomposition.items() if not k and len(t) == 2 and c not in excluded),
       'CCC_RUNS :: %d' % sum(1 for i, c in enumerate(keys) if i == 0 or keys[i - 1] != c - 1 or combining[keys[i - 1]] != combining[c])]

def emit(name, kind, items):
    out.append('@(rodata) %s := [%d]%s{' % (name, len(items), kind))
    line = ''
    for item in items:
        if len(line) + len(item) > 150:
            out.append(line)
            line = ''
        line += item + ','
    out.append(line)
    out.append('}')

emit('LOWER_RUNS', 'Case_Run', ['{%d,%d,%d,%d}' % r for r in lower_runs])
emit('UPPER_EXTRA_RUNS', 'Case_Run', ['{%d,%d,%d,%d}' % r for r in extra_runs])
emit('UPPER_SPECIAL', 'Case_Special', ['{%d,{%s}}' % (c, ','.join(map(str, (m + [0, 0])[:3]))) for c, m in sorted(special.items())])
emit('NORM_DATA', 'u8', list(map(str, norm)))
emit('CCC_DATA', 'u8', list(map(str, ccc)))
open(out_path, 'w').write('\n'.join(out) + '\n')
print(len(lower_runs) * 12, len(extra_runs) * 12, len(special) * 8, len(norm), len(ccc))
