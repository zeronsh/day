import re, subprocess, sys
from collections import defaultdict

ENDS = {'jmp', 'ret', 'ud2', 'int3', 'b', 'br', 'brk', 'udf'}
READS = ('cmp', 'test', 'push', 'bt', 'ucomisd', 'comisd', 'vucomisd', 'prefetch', 'str', 'stp', 'stur', 'stlr', 'cbz', 'cbnz', 'tbz', 'tbnz', 'cmn', 'tst', 'ccmp', 'prfm')


def registers(arm):
    if arm:
        names = {f'{kind}{i}': f'x{i}' for kind in 'xw' for i in range(31)} | {'sp': 'sp'}
        return names, 'sp', {f'x{i}' for i in range(18)}
    names = {}
    for x in 'abcd': names |= {f'r{x}x': f'r{x}x', f'e{x}x': f'r{x}x', f'{x}x': f'r{x}x', f'{x}l': f'r{x}x'}
    for x in ('si', 'di', 'bp', 'sp'): names |= {f'r{x}': f'r{x}', f'e{x}': f'r{x}', x: f'r{x}', f'{x}l': f'r{x}'}
    for i in range(8, 16): names |= {f'r{i}{part}': f'r{i}' for part in ('', 'd', 'w', 'b')}
    return names, 'rsp', {'rax', 'rcx', 'rdx', 'rsi', 'rdi', 'r8', 'r9', 'r10', 'r11'}


def split(text):
    out, depth, part = [], 0, ''
    for c in text:
        depth += (c in '[{(') - (c in ']})')
        if c == ',' and depth == 0: out.append(part.strip()); part = ''
        else: part += c
    return out + [part.strip()] if part.strip() else out


def number(text):
    m = re.search(r'(-?)(0x[0-9a-f]+|\d+)$', text)
    return int(m[2], 0) * (-1 if m[1] else 1) if m and '[' not in text and not re.match(r'[a-z]', text) else None


class Program:
    def __init__(self, path):
        text = subprocess.run(['llvm-objdump', '-d', '--no-show-raw-insn', '--x86-asm-syntax=intel', path], capture_output=True, text=True, check=True).stdout
        self.arm = bool(re.search('aarch64|arm64', text[:300]))
        self.names, self.sp, self.scratch = registers(self.arm)
        self.calls = {'bl', 'blr'} if self.arm else {'call'}
        self.code, f = {}, None
        for line in text.split('\n'):
            if m := re.match(r'^[0-9a-f]+ <(.+)>:$', line): f = self.code[m[1]] = []
            elif f is not None and (m := re.match(r'^\s*([0-9a-f]+):\s+(\S+)\s*(.*?)(?:\s+(?:# |//|;).*)?$', line)): f.append(self.step(int(m[1], 16), m[2], m[3]))
        self.code = {name: steps for name, steps in self.code.items() if steps}
        self.starts = {steps[0][0]: name for name, steps in self.code.items()}
        self.follow()

    def step(self, at, op, rest):
        call = op in self.calls
        jump = (op.startswith('b.') or op in ('b', 'cbz', 'cbnz', 'tbz', 'tbnz')) if self.arm else op.startswith('j')
        to = re.search(r'0x([0-9a-f]+)\s*(?:<|$)', rest) if call or jump else None
        return at, op, split(rest), call, jump, int(to[1], 16) if to else None, f'{at:x} {op} {rest}'

    def register(self, text): return self.names.get(text)

    def memory(self, text):
        m = re.search(r'\[([^\]]*)\]', text)
        if not m: return None
        used, by = [], 0
        for sign, part in re.findall(r'([-+]?)\s*([^-+\s,\[\]]+)', m[1].replace('#', '')):
            if re.fullmatch(r'0x[0-9a-f]+|\d+', part): by += int(part, 0) * (-1 if sign == '-' else 1)
            else: used += [(('*' in part), self.names[x]) for x in part.split('*') if x in self.names]
        used = [r for _, r in sorted(used, key=lambda u: u[0])]
        return (used[0], used[1] if len(used) > 1 else None, by) if used else None

    def writes(self, op, ops):
        if op.startswith(READS) or op in self.calls: return []
        out = [self.register(o) for o in ops[:2 if op.startswith('ldp') or op in ('xchg', 'xadd') else 1]]
        return [r for r in out if r] + (['rax', 'rdx'] if op in ('mul', 'imul', 'div', 'idiv') and len(ops) == 1 else [])

    def follow(self):
        callers, called, self.changed, kept = defaultdict(set), defaultdict(set), {}, {}
        for f, steps in self.code.items():
            own = {s[0] for s in steps}
            for _, _, _, call, jump, to, _ in steps:
                if call or jump and to is not None and to not in own: called[f].add(self.starts.get(to, '?') if to is not None else '*')
            back = {self.register(o) for _, op, ops, *_ in steps if op == 'pop' or op.startswith('ld') and '[sp' in ' '.join(ops) for o in ops[:2]}
            kept[f] = back if not self.arm else {r for r in back if r and r != 'sp' and int(r[1:]) > 18}
            self.changed[f] = {r for s in steps for r in self.writes(s[1], s[2])} - kept[f]
        self.collect = {f for f in self.code if f.startswith('gc.gc_enter')} | {'*'}
        grows = True
        while grows:
            more = {f for f, to in called.items() if f not in self.collect and to & self.collect}
            self.collect |= more
            grows = bool(more)
            for f, to in called.items():
                n = self.changed[f].union(*(self.changed.get(g, set()) - kept[f] for g in to))
                if n != self.changed[f]: self.changed[f] = n; grows = True

    def collects(self, to): return to is None or self.starts.get(to) in self.collect

    def places(self, f):
        steps = self.code[f]
        if not any(s[3] and self.collects(s[5]) for s in steps): return set()
        index = {s[0]: k for k, s in enumerate(steps)}
        first = {r: frozenset({(steps[0][0], False, None)}) for r in set(self.names.values()) - {self.sp}}
        states, depths, work, found = {0: first}, {0: 0}, [0], set()
        while work:
            k = work.pop()
            (at, op, ops, call, jump, to, line), s, depth = steps[k], dict(states[k]), depths[k]
            spot = lambda m: ('s', m[2] + depth) if m and m[0] == self.sp and not m[1] else None
            reads = [m for o in ops if (m := self.memory(o))]
            fresh = frozenset({(at, False, None)})
            for m in reads:
                if op == 'lea' or m[0] == self.sp: continue
                for r in m[:2]:
                    for made, outside, across in s.get(r, ()):
                        if across and (outside or r == m[0] and not m[1] and m[2] < 0): found.add((made, across, line))
            if call:
                if self.collects(to): s = {r: frozenset((made, outside, at) for made, outside, _ in v) for r, v in s.items()}
                for r in self.changed.get(self.starts.get(to), self.scratch): s[r] = fresh
            elif op == 'push': depth -= 8; s[('s', depth)] = s.get(self.register(ops[0]), fresh)
            elif op == 'pop': s[self.register(ops[0])] = s.get(('s', depth), fresh); depth += 8
            else: depth = self.moved(s, at, op, ops, depth, spot, fresh)
            if self.arm and reads and reads[0][0] == self.sp: depth += reads[0][2] if ops[-1].endswith('!') else number(ops[-1].lstrip('#')) or 0
            for n in ([k + 1] if op not in ENDS and k + 1 < len(steps) else []) + ([index[to]] if jump and to in index else []):
                if n not in states: states[n], depths[n] = dict(s), depth; work.append(n); continue
                more = {r: states[n].get(r, frozenset()) | v for r, v in s.items() if not v <= states[n].get(r, frozenset()) and len(states[n].get(r, ())) < 24}
                if more: states[n] |= more; work.append(n)
        return found

    def moved(self, s, at, op, ops, depth, spot, fresh):
        written, source, below = self.writes(op, ops), None, None
        by = number(ops[-1].lstrip('#')) if ops else None
        if written and written[0] == self.sp: return depth + (by or 0) * {'add': 1, 'sub': -1}.get(op, 0)
        if self.arm and op in ('stp', 'ldp') and (q := spot(self.memory(ops[2]))):
            for n, o in enumerate(ops[:2]):
                if op == 'stp': s[('s', q[1] + 8 * n)] = s.get(self.register(o), fresh)
                elif self.register(o): s[self.register(o)] = s.get(('s', q[1] + 8 * n), fresh)
            return depth
        if len(ops) == 2 and (op.startswith('mov') or self.arm and op in ('ldr', 'str')):
            into, of = ops[::-1] if self.arm and op == 'str' else ops
            source = s.get(self.register(of), fresh) if self.register(of) else s.get(spot(self.memory(of)))
            if q := spot(self.memory(into)): s[q] = source or fresh
        elif op == 'lea' and (m := self.memory(ops[1])) and m[2] < 0: below = m[0]
        elif op in ('sub', 'dec', 'neg') or op == 'add' and (by or 0) < 0: below = self.register(ops[1] if self.arm else ops[0])
        if below == self.sp: below = None
        for r in written:
            s[r] = source or (frozenset((at, True, across) for _, _, across in s.get(below, fresh)) if below else fresh)
        return depth


def told(path):
    p, out = Program(path), {}
    lines = {s[0]: s[6] for steps in p.code.values() for s in steps}
    for f in p.code:
        for made, across, use in p.places(f):
            key = f, re.sub(r'\b(?:%s)\b' % '|'.join(sorted(p.names, key=len, reverse=True)), 'R', use.split(' ', 1)[1])
            out.setdefault(key, (lines[made], lines[across], use))
    return out, len(p.code), len(p.collect)


if len(sys.argv) not in (2, 3): sys.exit('usage: tools/cells-outside.py PROGRAM [OLDER-PROGRAM]')
new, functions, collect = told(sys.argv[1])
old = told(sys.argv[2])[0] if len(sys.argv) > 2 else {}
for (f, use), (made, across, line) in sorted(new.items()):
    if (f, use) not in old: print(f'{f}: {line} | kept across {across} | from {made}')
print(f'{len(new.keys() - old.keys())} places in {functions} functions, {collect} may collect')
