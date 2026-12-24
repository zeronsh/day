#!/usr/bin/env python3
import os, struct, sys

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

def varint(n):
    parts = [n & 127]
    n >>= 7
    while n:
        parts.append(n & 127 | 128)
        n >>= 7
    return parts[::-1]

category = ['Cn'] * LIMIT
simple_upper = {}
bidi_mirrored = set()
range_start = None
for f in rows('UnicodeData.txt'):
    cp = int(f[0], 16)
    if f[1].endswith(', First>'):
        range_start = cp
    first = range_start if f[1].endswith(', Last>') else cp
    for c in range(first, cp + 1):
        category[c] = f[2]
        if f[9] == 'Y':
            bidi_mirrored.add(c)
    if f[12]:
        simple_upper[cp] = int(f[12], 16)

full_upper = {int(f[0], 16): f[3].split() for f in rows('SpecialCasing.txt') if len(f) < 6 or not f[4]}

gc_aliases, script_aliases = [], []
for f in rows('PropertyValueAliases.txt'):
    if f[0] == 'gc':
        gc_aliases.append(list(dict.fromkeys(f[1:])))
    if f[0] == 'sc':
        script_aliases.append(list(dict.fromkeys(f[1:])))
leaf_order = ['Lu', 'Ll'] + sorted(set(category) - {'Lu', 'Ll'})
assert len(leaf_order) == 30
groups = {'LC': ['Lu', 'Ll', 'Lt'], 'L': ['Lu', 'Ll', 'Lt', 'Lm', 'Lo'], 'M': ['Mn', 'Mc', 'Me'], 'N': ['Nd', 'Nl', 'No'],
          'P': ['Pc', 'Pd', 'Ps', 'Pe', 'Pi', 'Pf', 'Po'], 'S': ['Sm', 'Sc', 'Sk', 'So'], 'Z': ['Zs', 'Zl', 'Zp'],
          'C': ['Cc', 'Cf', 'Cs', 'Co', 'Cn']}
gc_masks = [sum(1 << leaf_order.index(l) for l in groups.get(names[0], [names[0]])) for names in gc_aliases]

gc_runs = []
ALTERNATING = 30
i = 0
while i < LIMIT:
    j = i
    while j + 1 < LIMIT and {category[j], category[j + 1]} == {'Lu', 'Ll'}:
        j += 1
    if j - i >= 2:
        kind, n = ALTERNATING + (category[i] == 'Ll'), j - i + 1
    else:
        j = i
        while j + 1 < LIMIT and category[j + 1] == category[i]:
            j += 1
        kind, n = leaf_order.index(category[i]), j - i + 1
        if n > 1 and j + 1 < LIMIT and {category[j], category[j + 1]} == {'Lu', 'Ll'}:
            k = j
            while k + 1 < LIMIT and {category[k], category[k + 1]} == {'Lu', 'Ll'}:
                k += 1
            if k - j >= 2:
                n -= 1
    gc_runs += [kind << 3 | n - 1] if n <= 7 else [kind << 3 | 7] + varint(n - 8)
    i += n

script_names = [a for a in script_aliases if a[0] not in ('Zzzz', 'Hrkt')]
script_index = {n: i for i, a in enumerate(script_names) for n in a}
UNKNOWN = len(script_names)
script = [UNKNOWN] * LIMIT
for f in rows('Scripts.txt'):
    a, b = span(f[0])
    for c in range(a, b + 1):
        script[c] = script_index[f[1]]
script_runs = []
i = 0
while i < LIMIT:
    j = i
    while j < LIMIT and script[j] == script[i]:
        j += 1
    script_runs += varint(j - i) + [script[i]]
    i = j

extensions = {}
for f in rows('ScriptExtensions.txt'):
    a, b = span(f[0])
    for c in range(a, b + 1):
        extensions[c] = sorted(script_index[s] for s in f[1].split())
extension_runs, last = [], 0
for a in sorted(extensions):
    if a < last:
        continue
    b = a
    while extensions.get(b + 1) == extensions[a]:
        b += 1
    extension_runs += varint(a - last) + varint(b - a) + [len(extensions[a])] + extensions[a]
    last = b + 1

binary = {}
for name in ('PropList.txt', 'DerivedCoreProperties.txt', 'emoji-data.txt', 'DerivedNormalizationProps.txt'):
    for f in rows(name):
        if len(f) == 2:
            a, b = span(f[0])
            binary.setdefault(f[1], set()).update(range(a, b + 1))
binary['Bidi_Mirrored'] = bidi_mirrored
wanted = '''ID_Start ID_Continue XID_Start XID_Continue Alphabetic Uppercase Lowercase Cased Case_Ignorable
Changes_When_Lowercased Changes_When_Uppercased Changes_When_Titlecased Changes_When_Casemapped Changes_When_Casefolded
Changes_When_NFKC_Casefolded Grapheme_Extend Grapheme_Base Default_Ignorable_Code_Point Math Pattern_Syntax
Emoji Emoji_Presentation Extended_Pictographic Emoji_Modifier Emoji_Modifier_Base Regional_Indicator Emoji_Component
Unified_Ideograph Ideographic ASCII_Hex_Digit Hex_Digit Bidi_Control Bidi_Mirrored Dash Deprecated Diacritic Extender
IDS_Binary_Operator IDS_Trinary_Operator Join_Control Logical_Order_Exception Noncharacter_Code_Point Pattern_White_Space
White_Space Quotation_Mark Radical Terminal_Punctuation Sentence_Terminal Soft_Dotted Variation_Selector'''.split()
assert len(wanted) == 50 and all(w in binary for w in wanted)
short = {f[1]: f[0] for f in rows('PropertyAliases.txt')}
short.update({f[1]: f[2] for f in rows('PropertyAliases.txt') if len(f) > 2 and f[1] == 'White_Space'})
short.update({'Emoji_Component': 'EComp', 'Emoji_Modifier': 'EMod', 'Emoji_Modifier_Base': 'EBase', 'Emoji_Presentation': 'EPres', 'Extended_Pictographic': 'ExtPict'})

def bits_of(cps):
    row = bytearray(LIMIT // 8)
    for c in cps:
        row[c >> 3] |= 1 << (c & 7)
    return int.from_bytes(row, 'little')

def edges(bits):
    toggles = (bits ^ bits << 1).to_bytes(LIMIT // 8 + 1, 'little')
    return [i * 8 + k for i, b in enumerate(toggles) if b for k in range(8) if b >> k & 1]

def toggled(bits):
    out, last = [], 0
    for e in edges(bits):
        out += varint(e - last)
        last = e
    return out

leaves = [set() for _ in leaf_order]
for c, name in enumerate(category):
    leaves[leaf_order.index(name)].add(c)
leaf_bits = [bits_of(s) for s in leaves]

def cost(bits):
    return (bits ^ bits << 1).bit_count()

def recipe(target, known):
    best = None
    for base in [None] + list(range(len(known))):
        rest = target ^ (known[base] if base is not None else 0)
        mask, now = 0, cost(rest)
        while True:
            tries = [(cost(rest ^ leaf), i) for i, leaf in enumerate(leaf_bits)]
            least, i = min(tries)
            if least >= now:
                break
            rest, mask, now = rest ^ leaf_bits[i], mask ^ 1 << i, least
        if best is None or now < best[0]:
            best = (now, mask, base, rest)
    return best

binary_names, binary_data, known = [], [], []
for name in wanted:
    binary_names.append(list(dict.fromkeys([name, short.get(name, name)])))
    target = bits_of(binary[name])
    _, mask, base, rest = recipe(target, known)
    known.append(target)
    body = [255 if base is None else base] + list(struct.pack('<I', mask)) + toggled(rest)
    binary_data += varint(len(body)) + body

def upper_canonical(c):
    full = full_upper.get(c)
    if full and len(full) != 1:
        return c
    u = simple_upper.get(c, c)
    return c if u > 0xffff or (c >= 128 and u < 128) else u

upper_map = {c: upper_canonical(c) for c in range(0x10000) if upper_canonical(c) != c}
fold_map = {int(f[0], 16): int(f[2], 16) for f in rows('CaseFolding.txt') if f[1] in 'CS'}

def case_runs(m):
    out, used, last = [], set(), 0
    for c in sorted(m):
        if c in used:
            continue
        best = None
        for step in (1, 2):
            n = 1
            while c + n * step in m and c + n * step not in used and m[c + n * step] - (c + n * step) == m[c] - c:
                n += 1
            if best is None or n > best[0]:
                best = (n, step)
        n, step = best
        used.update(c + k * step for k in range(n))
        delta = m[c] - c
        out += varint(c - last) + varint((n - 1) << 1 | step - 1) + varint(abs(delta) << 1 | (delta < 0))
        last = c
    return out

single, with_vs, flags, tags, modifiers = set(), set(), [], [], []
keycaps = []
for f in rows('emoji-sequences.txt'):
    kind = f[1]
    if '..' in f[0] or ' ' not in f[0]:
        a, b = span(f[0])
        assert kind == 'Basic_Emoji'
        single.update(range(a, b + 1))
        continue
    seq = [int(x, 16) for x in f[0].split()]
    if kind == 'Basic_Emoji':
        assert len(seq) == 2 and seq[1] == 0xfe0f
        with_vs.add(seq[0])
    elif kind == 'Emoji_Keycap_Sequence':
        assert seq[1:] == [0xfe0f, 0x20e3]
        keycaps.append(seq[0])
    elif kind == 'RGI_Emoji_Flag_Sequence':
        flags += [seq[0] - 0x1f1e6, seq[1] - 0x1f1e6]
    elif kind == 'RGI_Emoji_Tag_Sequence':
        assert seq[0] == 0x1f3f4 and seq[-1] == 0xe007f
        tags += [c - 0xe0000 for c in seq[1:-1]] + [0]
    elif kind == 'RGI_Emoji_Modifier_Sequence':
        modifiers.append(tuple(seq))
    else:
        raise SystemExit(kind)
assert sorted(map(chr, keycaps)) == list('#*0123456789')
with_tones = {b for b, _ in modifiers}
assert set(modifiers) == {(b, m) for b in with_tones for m in range(0x1f3fb, 0x1f400)}

TONES = range(0x1f3fb, 0x1f400)
zwj = {tuple(int(x, 16) for x in f[0].split()) for f in rows('emoji-zwj-sequences.txt')}
templates = []
rest = set(zwj)
for seq in sorted(zwj):
    if seq not in rest:
        continue
    slots = [i for i, c in enumerate(seq) if c in TONES]
    group = {seq}
    for s in slots:
        group = {g[:s] + (t,) + g[s + 1:] for g in group for t in TONES}
    if slots and group <= rest:
        rest -= group
        templates.append([-1 if i in slots else c for i, c in enumerate(seq)])
    else:
        rest.discard(seq)
        templates.append(list(seq))
alphabet = sorted({c for t in templates for c in t if c != -1})
assert len(alphabet) < 254
zwj_data = [b for t in templates for b in [0 if c == -1 else alphabet.index(c) + 1 for c in t] + [255]]

def names(groups):
    return list(''.join(','.join(g) + ';' for g in groups).encode())

sections = {
    'category_names': names(gc_aliases),
    'category_masks': list(struct.pack(f'<{len(gc_masks)}I', *gc_masks)),
    'category_runs': gc_runs,
    'script_names': names(script_names + [['Unknown', 'Zzzz']]),
    'script_runs': script_runs,
    'extension_runs': extension_runs,
    'binary_names': names(binary_names),
    'binary': binary_data,
    'emoji_single': toggled(bits_of(single)),
    'emoji_styled': toggled(bits_of(with_vs)),
    'emoji_toned': toggled(bits_of(with_tones)),
    'emoji_flags': flags,
    'emoji_tags': tags,
    'emoji_alphabet': list(struct.pack(f'<{len(alphabet)}I', *alphabet)),
    'emoji_zwj': zwj_data,
    'upper': case_runs(upper_map),
    'fold': case_runs(fold_map),
}
at, head, body = 2 * (len(sections) + 1), [], b''
for data in sections.values():
    head.append(at + len(body))
    body += bytes(data)
head.append(at + len(body))
open(out_path, 'wb').write(struct.pack(f'<{len(head)}H', *head) + body)
print(at + len(body), {n: len(d) for n, d in sections.items()})
