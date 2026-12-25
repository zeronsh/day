#!/usr/bin/env python3
import json, os, random, subprocess, sys, tempfile

if len(sys.argv) < 3:
    sys.exit("usage: [DAY_REFERENCE=PATH] tools/check_unicode.py UCD CHECKER [SEED]\nCompares CHECKER, engine/unicode_check.dream built with dream, with the files in UCD and with DAY_REFERENCE or node.")
ucd, checker = sys.argv[1:3]
other = os.environ.get("DAY_REFERENCE", "node")
random.seed(int(sys.argv[3]) if len(sys.argv) > 3 else 1)
LIMIT = 0x110000

def rows(name):
    for line in open(os.path.join(ucd, name), encoding='utf-8'):
        line = line.split('#')[0].strip()
        if line and not line.startswith('@'):
            yield [f.strip() for f in line.split(';')]

def span(text):
    a, _, b = text.partition('..')
    return range(int(a, 16), int(b or a, 16) + 1)

category, upper, lower, combining, decomposition, first = ['Cn'] * LIMIT, {}, {}, {}, {}, 0
for f in rows('UnicodeData.txt'):
    cp = int(f[0], 16)
    if f[1].endswith(', First>'):
        first = cp
    for c in range(first if f[1].endswith(', Last>') else cp, cp + 1):
        category[c] = f[2]
    if f[12]:
        upper[cp] = int(f[12], 16)
    if f[13]:
        lower[cp] = int(f[13], 16)
    if f[3] != '0':
        combining[cp] = int(f[3])
    if f[5]:
        parts = f[5].split()
        decomposition[cp] = [int(x, 16) for x in parts[parts[0].startswith('<'):]]
del lower[0x130]
special = {int(f[0], 16) for f in rows('SpecialCasing.txt') if (len(f) < 6 or not f[4]) and len(f[3].split()) > 1}
folded = {int(f[0], 16): int(f[2], 16) for f in rows('CaseFolding.txt') if f[1] in 'CS'}
has = {}
for f in rows('DerivedCoreProperties.txt'):
    if len(f) == 2:
        has.setdefault(f[1], set()).update(span(f[0]))
kinds = {k: i for i, k in enumerate(sorted(set(category)))}

SHOW = 'const u=s=>{let r=[];for(let i=0;i<s.length;i++)r.push(s.charCodeAt(i).toString(16));return r.join(".")};let out=[];'
EACH = SHOW + r'''for(let c=0;c<0x110000;c++){const s=String.fromCodePoint(c);
out.push(c.toString(16)+" "+u(s.toLowerCase())+" "+u(s.toUpperCase())+" "+(/^\p{ID_Start}$/u.test(s)?1:0)+(/^\p{ID_Continue}$/u.test(s)?1:0)+(/^\s$/u.test(s)?1:0));
if(out.length==20000){console.log(out.join("\n"));out=[]}}if(out.length)console.log(out.join("\n"))'''
FORMS = r'''`.split("\n"))){const s=String.fromCharCode(...l.split(".").slice(0,-1).map(x=>parseInt(x,16)));
out.push([s.normalize("NFC"),s.normalize("NFD"),s.normalize("NFKC"),s.normalize("NFKD"),s.toLowerCase(),s.toUpperCase()].map(u).join(" "));
if(out.length==5000){console.log(out.join("\n"));out=[]}}if(out.length)console.log(out.join("\n"))'''

def units(cps):
    out = []
    for c in cps:
        out += [0xd800 + (c - 0x10000 >> 10), 0xdc00 + (c & 1023)] if c > 0xffff else [c]
    return ''.join('%x.' % x for x in out)

lines, wanted = [], []
for f in rows('NormalizationTest.txt'):
    column = [units(int(x, 16) for x in text.split()) for text in f[:5]]
    for i in range(5):
        lines.append(column[i])
        wanted.append([column[k][:-1] for k in ((1, 2, 3, 4) if i < 3 else (3, 4, 3, 4))])
lines += [units([c]) for c in range(LIMIT) if category[c] not in ('Cn', 'Co')]
pairs = [t for t in decomposition.values() if len(t) == 2]
pools = [sorted(decomposition), sorted(combining), sorted(combining), sorted({t[1] for t in pairs}), sorted({t[0] for t in pairs}),
         sorted(set(upper) | set(lower)), [0x3a3], sorted(has['Case_Ignorable']), range(0x20, 0x7f), range(0xa0, 0x180), range(0x400, 0x460),
         range(0x1100, 0x1200), range(0x4e00, 0x4f00), range(0xac00, 0xd7a4), range(0xd800, 0xe000)]
for _ in range(120000):
    few = random.sample(pools, random.randint(1, 5))
    lines.append(units(random.choice(random.choice(few)) for _ in range(random.choice((2, 3, 5, 8, 20, 60)))))

def run(*command):
    return subprocess.Popen(command, stdout=subprocess.PIPE, text=True)

with tempfile.TemporaryDirectory() as room:
    paths = [os.path.join(room, n) for n in ('each.js', 'forms.js', 'forms.txt')]
    for path, text in zip(paths, (EACH, SHOW + 'for(const l of (`' + '\n'.join(lines) + FORMS, '\n'.join(lines) + '\n')):
        open(path, 'w').write(text)
    jobs = [run(other, paths[0]), run(checker), run(other, paths[1]), run(checker, paths[2])]
    each_other, each, forms_other, forms = [[l.rstrip() for l in job.stdout] for job in jobs]

def canonical(c):
    u = upper.get(c, c)
    return c if c > 0xffff or c in special or u > 0xffff or c >= 128 > u else u

bad = {'ucd': 0, 'other code points': abs(len(each) - len(each_other)), 'normalization test': 0, 'other strings': abs(len(forms) - len(forms_other))}
for line, told in zip(each, each_other):
    f = line.split(' ')
    c = int(f[0], 16)
    flags = (c in has['ID_Start'], c in has['ID_Continue'], category[c] == 'Zs' or c in (9, 10, 11, 12, 13, 0x2028, 0x2029, 0xfeff))
    maps = (kinds[category[c]], lower.get(c, c), c if c in special else upper.get(c, c), folded.get(c, c), canonical(c))
    bad['ucd'] += f[3:] != [''.join('01'[x] for x in flags)] + ['%x' % x for x in maps]
    bad['other code points'] += f[:4] != told.split(' ')
for want, line in zip(wanted, forms):
    bad['normalization test'] += line.split(' ')[:4] != want
for line, mine, told in zip(lines, forms, forms_other):
    if mine != told:
        bad['other strings'] += 1
        print('differs:', line[:300])
print(len(each), 'code points,', len(wanted), 'cases of NormalizationTest,', len(forms), 'strings; wrong:', bad)
sys.exit(any(bad.values()))
