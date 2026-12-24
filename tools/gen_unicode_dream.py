#!/usr/bin/env python3
import os, sys

ucd, out_path = sys.argv[1], sys.argv[2]
LIMIT = 0x110000

def rows(name):
    for line in open(os.path.join(ucd, name), encoding='utf-8'):
        line = line.split('#')[0].strip()
        if line and not line.startswith('@'):
            yield [f.strip() for f in line.split(';')]

def span(text):
    a, _, b = text.partition('..')
    return int(a, 16), int(b or a, 16)

category = ['Cn'] * LIMIT
upper, lower, combining, decomposition = {}, {}, {}, {}
range_start = None
for f in rows('UnicodeData.txt'):
    cp = int(f[0], 16)
    if f[1].endswith(', First>'):
        range_start = cp
    for c in range(range_start if f[1].endswith(', Last>') else cp, cp + 1):
        category[c] = f[2]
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
folded = {int(f[0], 16): int(f[2], 16) for f in rows('CaseFolding.txt') if f[1] in 'CS'}
has = {}
for name in ('PropList.txt', 'DerivedCoreProperties.txt', 'DerivedNormalizationProps.txt'):
    for f in rows(name):
        if len(f) == 2 or f[1] in ('NFC_QC', 'NFKC_QC'):
            a, b = span(f[0])
            has.setdefault('+'.join(f[1:]), set()).update(range(a, b + 1))
del lower[0x130]

KINDS = sorted(set(category))
assert len(KINDS) == 30
ALTERNATING, CHUNK = 30, 32
CASES = {'Lu', 'Ll'}

def varint(n):
    parts = [n & 127]
    n >>= 7
    while n:
        parts.append(n & 127 | 128)
        n >>= 7
    return parts[::-1]

def alternates(i):
    j = i
    while j + 1 < LIMIT and {category[j], category[j + 1]} == CASES:
        j += 1
    return j - i + 1

def category_runs():
    i = 0
    while i < LIMIT:
        n = alternates(i)
        if n >= 3:
            yield i, ALTERNATING + (category[i] == 'Ll'), n
        else:
            j = i
            while j + 1 < LIMIT and category[j + 1] == category[i]:
                j += 1
            n = j - i + 1
            if n > 1 and alternates(j) >= 3:
                n -= 1
            yield i, KINDS.index(category[i]), n
        i += n

data, starts = [], []

def put_run(at, kind, n):
    if len(data) % CHUNK == 0:
        starts.append(at)
    item = [kind << 3 | n - 1] if n <= 7 else [kind << 3 | 7] + varint(n - 8)
    if len(data) % CHUNK + len(item) > CHUNK:
        data.append(kind << 3 | 5)
        put_run(at + 6, kind, n - 6)
    else:
        data.extend(item)

for run in category_runs():
    put_run(*run)

def category_of(c):
    k = max(i for i, s in enumerate(starts) if s <= c)
    at, i = starts[k], k * CHUNK
    while True:
        kind, n = data[i] >> 3, (data[i] & 7) + 1
        i += 1
        if n == 8:
            extra = 0
            while True:
                extra = extra << 7 | data[i] & 127
                i += 1
                if data[i - 1] < 128:
                    break
            n += extra
        if c < at + n:
            return KINDS[kind] if kind < ALTERNATING else ('Lu', 'Ll')[(kind + c - at) % 2]
        at += n

for c in list(range(0, 0x3400)) + list(range(0x9f00, 0x20000)) + list(range(0x20000, LIMIT, 251)):
    assert category_of(c) == category[c], hex(c)

def of_kinds(*kinds):
    return {c for c in range(LIMIT) if category[c] in kinds}

START_MORE = {0x1885, 0x1886, 0x2118, 0x212e, 0x309b, 0x309c}
CONTINUE_MORE = {0xb7, 0x387, 0x19da, 0x200c, 0x200d, 0x30fb, 0xff65, *range(0x1369, 0x1372)}
letters = of_kinds('Lu', 'Ll', 'Lt', 'Lm', 'Lo', 'Nl') - {0x2e2f}
assert letters | START_MORE == has['ID_Start']
assert letters | of_kinds('Mn', 'Mc', 'Nd', 'Pc') | START_MORE | CONTINUE_MORE == has['ID_Continue']
IGNORABLE_MORE = {0x27, 0x2e, 0x3a, 0xb7, 0x387, 0x55f, 0x5f4, 0x2018, 0x2019, 0x2024, 0x2027, 0xfe13, 0xfe52, 0xfe55, 0xff07, 0xff0e, 0xff1a}
CASED_MORE = {0xaa, 0xba, *range(0x2160, 0x2180), *range(0x24b6, 0x24ea), *range(0x1f130, 0x1f14a), *range(0x1f150, 0x1f16a), *range(0x1f170, 0x1f18a)}
ignorable = of_kinds('Mn', 'Me', 'Cf', 'Lm', 'Sk') | IGNORABLE_MORE
assert ignorable == has['Case_Ignorable']
assert of_kinds('Lu', 'Ll', 'Lt') | CASED_MORE == has['Cased'] - ignorable

UP, DOWN, ALTERNATE, TITLE = 0, 1, 2, 3

def shift(c):
    return lower.get(c, c) - c, 0 if c in special else upper.get(c, c) - c

def case_runs():
    c = 0
    while c < 0x20000:
        both = shift(c)
        if both == (0, 0):
            c += 1
            continue
        alternate, same = 0, 1
        while shift(c + alternate) == ((0, -1) if alternate % 2 else (1, 0)):
            alternate += 1
        while shift(c + same) == both:
            same += 1
        if alternate >= max(same, 2):
            yield c, alternate, ALTERNATE, 0
            c += alternate
        else:
            assert both[0] == 0 or both[1] == 0 or both == (1, -1)
            yield c, same, TITLE if all(both) else UP if both[0] else DOWN, both[0] or both[1]
            c += same

runs = list(case_runs())
assert all(n <= 256 for _, n, _, _ in runs)
assert max(max(lower), max(upper)) < 0x20000

def cased(c, up):
    found = [r for r in runs if r[0] <= c < r[0] + r[1]]
    if not found:
        return c
    start, _, kind, delta = found[0]
    if kind == ALTERNATE:
        odd = (c - start) % 2
        return c + (0 if odd != up else -1 if up else 1)
    if kind == TITLE:
        return c - 1 if up else c + 1
    return c & 0x10000 | (c + delta) & 0xffff if (kind == DOWN) == up else c

ODD_FOLDS = {0x131: 0x131, 0x1fd3: 0x390, 0x1fe3: 0x3b0, 0xfb05: 0xfb06}

def fold(c):
    if c in ODD_FOLDS:
        return ODD_FOLDS[c]
    if 0x13a0 <= c < 0x1400 or 0xab70 <= c < 0xabc0:
        return cased(c, True)
    return cased(cased(c, True), False)

for c in sorted(set(upper) | set(lower) | set(special) | set(folded)):
    assert cased(c, False) == lower.get(c, c), hex(c)
    assert cased(c, True) == (c if c in special else upper.get(c, c)), hex(c)
    assert fold(c) == folded.get(c, c), hex(c)

def iota(c):
    return [0x1f08 + (0, 0x20, 0x60)[(c - 0x1f80) >> 4] + (c & 7), 0x399]

for c in range(0x1f80, 0x1fb0):
    assert special.pop(c) == iota(c)
tails = sorted({tuple((m + [0])[1:3]) for m in special.values()})

RATE, HALF, SLOTS = 4, 2048, 128

class Coder:
    def __init__(self):
        self.odds, self.low, self.range, self.shifts, self.log = {}, 0, 0xffffffff, 0, []
    def bit(self, slot, b):
        p = HALF if slot is None else self.odds.get(slot, HALF)
        bound = (self.range >> 12) * p
        if b:
            self.low += bound
            self.range -= bound
            p -= p >> RATE
        else:
            self.range = bound
            p += 4096 - p >> RATE
        if slot is not None:
            self.odds[slot] = p
        while self.range < 1 << 24:
            self.low <<= 8
            self.range <<= 8
            self.shifts += 1
    def number(self, model, v):
        self.log.append((model, v))
        base = model * SLOTS
        self.bit(base, int(v != 0))
        if v == 0:
            return
        size, node = v.bit_length(), 1
        assert size <= 20
        for i in reversed(range(5)):
            b = size >> i & 1
            self.bit(base + node, b)
            node = node * 2 + b
        node = 1
        for i in reversed(range(size - 1)):
            b = v >> i & 1
            self.bit(base + 32 + size * 4 + node if node < 4 else None, b)
            node = node * 2 + b
    def bytes(self):
        return self.low.to_bytes(self.shifts + 4, 'big').rstrip(b'\0')

class Decoder:
    def __init__(self, data):
        self.odds, self.range, self.at = {}, 0xffffffff, 4
        self.data = data + bytes(8)
        self.code = int.from_bytes(self.data[:4], 'big')
    def bit(self, slot):
        p = HALF if slot is None else self.odds.get(slot, HALF)
        bound = (self.range >> 12) * p
        b = self.code >= bound
        if b:
            self.code -= bound
            self.range -= bound
            p -= p >> RATE
        else:
            self.range = bound
            p += 4096 - p >> RATE
        if slot is not None:
            self.odds[slot] = p
        for _ in range(2):
            if self.range < 1 << 24:
                self.range <<= 8
                self.code = self.code << 8 | self.data[self.at]
                self.at += 1
        assert self.code < self.range and self.range >> 24
        return int(b)
    def number(self, model):
        base, node, v = model * SLOTS, 1, 1
        if not self.bit(base):
            return 0
        for _ in range(5):
            node = node * 2 + self.bit(base + node)
        for _ in range(node - 33):
            v = v * 2 + self.bit(base + 32 + (node - 32) * 4 + v if v < 4 else None)
        return v

GAP, SHAPE, PART, CLASS_GAP, CLASS_LAST, CLASS = 0, 2, 4, 12, 13, 14
SINGLE, PAIR, EXCLUDED, UNSTABLE, RESTLESS = 0, 1, 2, 3, 4

def pair_shape(c):
    if c in excluded:
        return EXCLUDED
    if c in has['NFC_QC+M']:
        return RESTLESS
    assert c not in has['NFC_QC+N'] and c not in has['NFKC_QC+M']
    return UNSTABLE if c in has['NFKC_QC+N'] else PAIR

coder = Coder()
class_runs = []
for c in sorted(combining):
    if class_runs and class_runs[-1][1] == c - 1 and combining[c - 1] == combining[c]:
        class_runs[-1][1] = c
    else:
        class_runs.append([c, c, combining[c]])
at = 0
for first, last, value in class_runs:
    coder.number(CLASS_GAP, first - at)
    coder.number(CLASS_LAST, last - first)
    coder.number(CLASS, value)
    at = last + 1

excluded = has['Full_Composition_Exclusion']
canonical = [c for c in sorted(decomposition) if not decomposition[c][0]]
compatible = [c for c in sorted(decomposition) if decomposition[c][0]]
shape, gap, moved = 0, 0, [0, 0]
assert all(len({t >> 16 for t in ts[1:]}) < 2 for _, ts in decomposition.values())
MOST_PARTS = max(len(t) for _, t in decomposition.values())
latest = [0] * MOST_PARTS
for group in (canonical, compatible):
    at = 0
    for c in group:
        compat, target = decomposition[c]
        coder.number(GAP + min(gap, 1), c - at)
        gap = c - at
        at = c + 1
        now = len(target) - 1
        if not compat:
            assert now < 2
            if now:
                now = pair_shape(c)
            else:
                assert c in excluded
        coder.number(SHAPE + min(shape, 1), now)
        shape = now
        for i, t in enumerate(target):
            delta = t - latest[i]
            coded = delta * 2 if delta >= 0 else -delta * 2 - 1
            later = min(i, 1)
            coder.number(PART + later * 4 + min(len(target) - 1, 1) * 2 + min(moved[later], 1), coded)
            latest[i], moved[later] = t, coded
packed = coder.bytes()
decoder = Decoder(packed)
assert all(decoder.number(model) == v for model, v in coder.log)

seconds = {t[1] for c, (k, t) in decomposition.items() if not k and len(t) == 2 and c not in excluded}

seconds |= {*range(0x1161, 0x1176), *range(0x11a8, 0x11c3)}

def places(entries):
    keys = set(entries) | set(combining) | seconds
    assert all(k < 0x20000 or 0x2f800 <= k < 0x2fc00 for k in keys)
    return len({k >> 5 for k in keys}) + 3, sum(1 + len(decomposition[c][1]) + (not decomposition[c][0] and len(decomposition[c][1]) == 2 and c not in excluded) for c in entries) + 1

out = []

def emit(name, typ, values):
    out.append(f'pub const {name}: [{typ}; {len(values)}] = [')
    line = '   '
    for v in values:
        item = f' {v},'
        if len(line) + len(item) > 101:
            out.append(line)
            line = '   '
        line += item
    out.append(line.rstrip(','))
    out.append(']')
    out.append('')

emit('CATEGORY_RUNS', 'u8', data)
emit('CATEGORY_STARTS', 'u32', starts)
emit('CASE_RUNS', 'u32', [start << 15 | n - 1 << 2 | kind for start, n, kind, _ in runs])
emit('CASE_SHIFTS', 'u16', [delta & 0xffff for _, _, _, delta in runs])
emit('LONGER', 'u16', sorted(special))
emit('LONGER_FIRST', 'u16', [special[c][0] for c in sorted(special)])
emit('LONGER_REST', 'u8', [tails.index(tuple((special[c] + [0])[1:3])) for c in sorted(special)])
emit('LONGER_TAILS', '(u16, u16)', [f'({a}, {b})' for a, b in tails])
emit('FORMS', 'u8', packed)
for name, value in (('CLASS_RUNS', len(class_runs)), ('CANONICAL', len(canonical)), ('COMPATIBLE', len(compatible)), ('MOST_PARTS', MOST_PARTS)):
    out.append(f'pub const {name}: usize = {value}')
for name, entries in (('CANONICAL_ROOM', canonical), ('WHOLE_ROOM', decomposition)):
    out.append(f'pub const {name}: (usize, usize) = {places(entries)}')
open(out_path, 'w').write('\n'.join(out) + '\n')
sizes = dict(categories=len(data), starts=len(starts) * 4, cases=len(runs) * 6, longer=len(special) * 5 + len(tails) * 4, forms=len(packed))
print(sizes, sum(sizes.values()), out[-8:])
