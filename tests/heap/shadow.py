import bisect
import subprocess
import sys

RAW = '''    int_to_ptr<T>(from.address() +% i *% size_of<T>())
}

foreign "day_own" {
    pub fn shadow_stress() -> u32
        needs ()
    pub fn shadow_alive(at: u64) -> bool
        needs ()
    pub fn shadow_word(at: u64) -> u64
        needs ()
    pub fn shadow_state(at: u64, bytes: u64, state: u64)
        needs ()
    fn shadow_copy(to: u64, at: u64, bytes: u64)
        needs ()
    fn shadow_check(at: u64, bytes: u64)
        needs ()
    fn shadow_seen(at: u64, bytes: u64, table: usize)
        needs ()
}

fn lanes_from<T: Copy, const N: usize>(at: u64) -> Simd<T, N> {
    var x: [u64; 16] = [0; 16]
    shadow_copy(addr_of_mut(mut x).address() as u64, at, (N * size_of<T>()) as u64)
    simd_load(ptr_cast<u64, T>(addr_of(x[0])))
}

pub fn shadow_known(at: u64, bytes: u64) { shadow_seen(at, bytes, watch_table().address()) }
'''

FREE, HEAD, REST = 0, 1, 2


def instead(old, new):
    return old, new


def after(old, new):
    return old, old + new


def before(old, new):
    return old, new + old


CHANGES = {
    'raw.dream': [
        instead('    from.add(i)\n}\n', '    shadow_check((from.address() +% i *% size_of<T>()) as u64, (n * size_of<T>()) as u64)\n' + RAW),
        instead('{ simd_load(spot<T>(at, N)) }', '{ lanes_from<T, N>(at) }'),
        instead('    simd_load(reach(slice_ptr(items), i, N))', '    lanes_from<T, N>((slice_ptr(items).address() + i * size_of<T>()) as u64)'),
    ],
    'heap.dream': [
        before('use ', 'use raw.{shadow_known, shadow_state, shadow_stress}\n'),
        after('        limit_at: limit,\n', '        stress: shadow_stress(),\n'),
        after('    if at == 0 { return None }\n', '    shadow_known(at as u64, reserve as u64)\n'),
        after('        self.bump[class].cur = next\n', f'        shadow_state(at, units as u64 * GRANULE, {HEAD})\n'),
        after('    store_beside(run, RUNS_AT, next)\n', f'    shadow_state(at, more, {HEAD})\n'),
        before('                    memory_clear(found.cur as usize,', f'                    shadow_state(found.cur, end - found.cur, {REST})\n'),
        after('                    memory_clear(found.cur as usize, (min(fresh, end) - found.cur) as usize)\n', f'                    shadow_state(found.cur, end - found.cur, {FREE})\n'),
        before('                return found.cur\n', f'                shadow_state(found.cur, units * GRANULE, {HEAD})\n'),
        after('        self.block(b).state = SMALL\n', f'        shadow_state(self.block_at(b), BLOCK, {FREE})\n'),
        after('        if start == 0 { return 0 }\n', f'        shadow_state(self.block_at(start), n as u64 * BLOCK, {FREE})\n        shadow_state(self.block_at(start), size as u64, {HEAD})\n'),
        before('        if zeroed {\n            memory_clear(at as usize + old,', f'        shadow_state(at, size as u64, {HEAD})\n'),
        before('        if self.cycle.phase >= PURGE || n >= held { return }', f'        let whole = (size as u64 + 15) / 16 * 16\n        shadow_state(at + whole, held as u64 * BLOCK - whole, {FREE})\n'),
        before('        for b in start..start + n { self.block(b).state = FREE_BLOCK }\n        self.give_span', f'        shadow_state(self.block_at(start), n as u64 * BLOCK, {FREE})\n'),
        instead('            for word in 0..units * 2 { put_word(at + word * 8, POISON) }', f'            shadow_state(at, units * GRANULE, {FREE})'),
        instead('        self.block(b).fresh = FRESH_ALL\n        for i in', '        if self.stress != 0 { self.block(b).fresh = FRESH_ALL }\n        for i in'),
    ],
    'gc.dream': [
        before('use ', 'use raw\n'),
        instead('                if h.stress != 0 { h.poison(b) }', '                h.poison(b)'),
        after('                h.block(b).state = FREE_BLOCK\n', f'                raw.shadow_state(h.block_at(b), BLOCK, {FREE})\n'),
        before('                for part in b..b + n {', f'                raw.shadow_state(h.block_at(b), n as u64 * BLOCK, {FREE})\n'),
    ],
    'mark.dream': [
        before('use ', 'use raw\n'),
        instead('(word_at(at) / 0x1_0000_0000) as u8 != FREE', '(raw.shadow_word(at) / 0x1_0000_0000) as u8 != FREE'),
    ],
    'buffer.dream': [
        before('use ', 'use raw\n'),
        instead('let kind = view.object.cell.kind', 'let kind = (raw.shadow_word(view.bits) >> 32) as u8'),
        instead('if (kind == TYPED_ARRAY ||', 'if !raw.shadow_alive(view.bits) { continue }\n            if (kind == TYPED_ARRAY ||'),
    ],
    'create.dream': [
        instead('    copy_pairs(from.above(1), to.above(1), n / 2)', '    copy_pairs(from.above(1), to.above(1), (n -| 1) / 2)\n    if n % 2 == 0 && n > 0 { to.put(n - 1, from.pick(n - 1)) }'),
    ],
}


def change(folder):
    for name, steps in CHANGES.items():
        path = f'{folder}/{name}'
        text = open(path).read()
        for old, new in steps:
            if old not in text:
                sys.exit(f'{name} no longer holds what the shadow stands beside: {old!r}')
            text = text.replace(old, new, 1)
        open(path, 'w').write(text)


def names(program):
    known = []
    for line in subprocess.run(['nm', program], capture_output=True, text=True).stdout.splitlines():
        parts = line.split(' ', 2)
        if len(parts) == 3 and parts[0] and parts[1] in 'tT':
            known.append((int(parts[0], 16), parts[2]))
    known.sort()
    places = [at for at, _ in known]
    told = []
    for line in sys.stdin:
        name = known[bisect.bisect_right(places, int(line.split()[1], 16)) - 1][1]
        if not told or told[-1] != name:
            told.append(name)
    print('  among ' + ', '.join(name for name in told if not name.startswith('shadow'))[:400])


if sys.argv[1] == '--names':
    names(sys.argv[2])
else:
    change(sys.argv[1])
