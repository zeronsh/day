#!/usr/bin/env python3
import os, re, sys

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

full_upper = {int(f[0], 16): [int(x, 16) for x in f[3].split()] for f in rows('SpecialCasing.txt') if len(f) < 6 or not f[4]}

gc_aliases, script_aliases = [], []
for f in rows('PropertyValueAliases.txt'):
    if f[0] == 'gc':
        gc_aliases.append(list(dict.fromkeys(f[1:])))
    if f[0] == 'sc':
        script_aliases.append(list(dict.fromkeys(f[1:])))
leaf_order = sorted(set(category))
assert len(leaf_order) == 30
groups = {'LC': ['Lu', 'Ll', 'Lt'], 'L': ['Lu', 'Ll', 'Lt', 'Lm', 'Lo'], 'M': ['Mn', 'Mc', 'Me'], 'N': ['Nd', 'Nl', 'No'],
          'P': ['Pc', 'Pd', 'Ps', 'Pe', 'Pi', 'Pf', 'Po'], 'S': ['Sm', 'Sc', 'Sk', 'So'], 'Z': ['Zs', 'Zl', 'Zp'],
          'C': ['Cc', 'Cf', 'Cs', 'Co', 'Cn']}
gc_names, gc_masks = [], []
for names in gc_aliases:
    gc_names.append(names)
    gc_masks.append(sum(1 << leaf_order.index(l) for l in groups.get(names[0], [names[0]])))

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
    if n <= 7:
        gc_runs.append(kind << 3 | n - 1)
    else:
        gc_runs += [kind << 3 | 7] + varint(n - 8)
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
wanted = '''ASCII_Hex_Digit Alphabetic Bidi_Control Bidi_Mirrored Case_Ignorable Cased Changes_When_Casefolded Changes_When_Casemapped
Changes_When_Lowercased Changes_When_NFKC_Casefolded Changes_When_Titlecased Changes_When_Uppercased Dash Default_Ignorable_Code_Point
Deprecated Diacritic Emoji Emoji_Component Emoji_Modifier Emoji_Modifier_Base Emoji_Presentation Extended_Pictographic Extender
Grapheme_Base Grapheme_Extend Hex_Digit IDS_Binary_Operator IDS_Trinary_Operator ID_Continue ID_Start Ideographic Join_Control
Logical_Order_Exception Lowercase Math Noncharacter_Code_Point Pattern_Syntax Pattern_White_Space Quotation_Mark Radical
Regional_Indicator Sentence_Terminal Soft_Dotted Terminal_Punctuation Unified_Ideograph Uppercase Variation_Selector White_Space
XID_Continue XID_Start'''.split()
short = {f[1]: f[0] for f in rows('PropertyAliases.txt')}
short.update({f[1]: f[2] for f in rows('PropertyAliases.txt') if len(f) > 2 and f[1] == 'White_Space'})
short.update({'Emoji_Component': 'EComp', 'Emoji_Modifier': 'EMod', 'Emoji_Modifier_Base': 'EBase', 'Emoji_Presentation': 'EPres', 'Extended_Pictographic': 'ExtPict'})

def boundaries(cps):
    out, prev = [], 0
    for a, b in ranges(cps):
        out += varint(a - prev) + varint(b - a)
        prev = b + 1
    return out

def ranges(cps):
    res = []
    for c in sorted(cps):
        if res and res[-1][1] == c - 1:
            res[-1][1] = c
        else:
            res.append([c, c])
    return res

binary_names, binary_data, binary_offsets = [], [], [0]
for name in wanted:
    binary_names.append(list(dict.fromkeys([name, short.get(name, name)])))
    binary_data += boundaries(binary[name])
    binary_offsets.append(len(binary_data))

def upper_canonical(c):
    full = full_upper.get(c)
    if full and len(full) != 1:
        return c
    u = simple_upper.get(c, c)
    if u > 0xffff or (c >= 128 and u < 128):
        return c
    return u

upper_map = {c: upper_canonical(c) for c in range(0x10000) if upper_canonical(c) != c}
fold_map = {int(f[0], 16): int(f[2], 16) for f in rows('CaseFolding.txt') if f[1] in 'CS'}

def case_runs(m):
    keys, out, used = sorted(m), [], set()
    for c in keys:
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
        out.append((c, n, step, m[c] - c))
    return out

single, with_vs, keycaps, flags, tags, modifiers = set(), set(), [], [], [], []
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
        tags.append(''.join(chr(c - 0xe0000) for c in seq[1:-1]))
    elif kind == 'RGI_Emoji_Modifier_Sequence':
        modifiers.append(tuple(seq))
    else:
        raise SystemExit(kind)
assert sorted(map(chr, keycaps)) == list('#*0123456789')
bases_without_rgi = binary['Emoji_Modifier_Base'] - {b for b, _ in modifiers}
assert set(modifiers) == {(b, m) for b in binary['Emoji_Modifier_Base'] - bases_without_rgi for m in range(0x1f3fb, 0x1f400)}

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
zwj_data = []
for t in templates:
    zwj_data += [0 if c == -1 else alphabet.index(c) + 1 for c in t] + [255]

out = ['package day', '']
total = 0

def emit(name, typ, values, size):
    global total
    total += size * len(values)
    out.append(f'@(rodata) {name} := [{len(values)}]{typ}{{')
    line = ''
    for v in values:
        item = f'{v},'
        if len(line) + len(item) > 150:
            out.append(line)
            line = ''
        line += item
    out.append(line)
    out.append('}')

def emit_names(name, groups):
    global total
    text = ';'.join(','.join(g) for g in groups) + ';'
    total += len(text)
    out.append(f'{name} :: "{text}"')

emit('UCD_CATEGORY_RUNS', 'u8', gc_runs, 1)
emit_names('UCD_CATEGORY_NAMES', gc_names)
emit('UCD_CATEGORY_MASKS', 'u32', gc_masks, 4)
emit('UCD_SCRIPT_RUNS', 'u8', script_runs, 1)
emit_names('UCD_SCRIPT_NAMES', script_names + [['Unknown', 'Zzzz']])
emit('UCD_SCRIPT_EXTENSION_RUNS', 'u8', extension_runs, 1)
emit_names('UCD_BINARY_NAMES', binary_names)
emit('UCD_BINARY_OFFSETS', 'u16', binary_offsets, 2)
emit('UCD_BINARY_RANGES', 'u8', binary_data, 1)
emit('UCD_EMOJI_SINGLE', 'u8', boundaries(single), 1)
emit('UCD_EMOJI_WITH_VS', 'u8', boundaries(with_vs), 1)
emit('UCD_EMOJI_FLAGS', 'u8', flags, 1)
emit('UCD_EMOJI_BASES_WITHOUT_RGI', 'u32', sorted(bases_without_rgi), 4)
emit_names('UCD_EMOJI_TAGS', [[t] for t in tags])
emit('UCD_EMOJI_ZWJ_ALPHABET', 'u32', alphabet, 4)
emit('UCD_EMOJI_ZWJ', 'u8', zwj_data, 1)
out.append('Case_Run :: struct { start: u32, count: u16, step: u16, delta: i32 }')
emit('UCD_UPPER_RUNS', 'Case_Run', ['{%d,%d,%d,%d}' % r for r in case_runs(upper_map)], 12)
emit('UCD_FOLD_RUNS', 'Case_Run', ['{%d,%d,%d,%d}' % r for r in case_runs(fold_map)], 12)
open(out_path, 'w').write('\n'.join(l for l in out if l != '' or l == out[1]) + '\n')
print('table bytes:', total, {n: len(v) for n, v in dict(gc=gc_runs, sc=script_runs, scx=extension_runs, binary=binary_data, zwj=zwj_data, upper=case_runs(upper_map), fold=case_runs(fold_map)).items()})
