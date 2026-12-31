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

HEAD, REST, FREE = 1, 2, 3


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
        before('use ', 'use day.raw.{shadow_known, shadow_state, shadow_stress}\n'),
        after('        limit_at: limit,\n', '        stress: shadow_stress(),\n'),
        after('    let most = (reserve / BLOCK as usize) as u32\n', '    shadow_known((space.at + space.front) as u64, reserve as u64)\n'),
        after('        self.bump[class].cur = next\n', f'        shadow_state(at, units as u64 * GRANULE, {HEAD})\n'),
        after('    part_store(mut vm, more +% RUNS_AT, next)\n', f'    shadow_state(at, more, {HEAD})\n'),
        instead('            if class < CLASS_LEAF { clear_run(from, end) }\n', f'            shadow_state(from, end - from, {REST})\n            if class < CLASS_LEAF {{ clear_run(from, end) }}\n            shadow_state(from, end - from, {FREE})\n'),
        before('                    clear_run(found.cur, min(fresh, end))\n', f'                    shadow_state(found.cur, end - found.cur, {REST})\n'),
        after('                    clear_run(found.cur, min(fresh, end))\n', f'                    shadow_state(found.cur, end - found.cur, {FREE})\n'),
        instead('                put_word(start +% i *% GRANULE, 0)\n', f'                shadow_state(start +% i *% GRANULE, GRANULE, {REST})\n                put_word(start +% i *% GRANULE, 0)\n                shadow_state(start +% i *% GRANULE, GRANULE, {FREE})\n'),
        instead('if from > at && self.block(b).class as usize < CLASS_LEAF { self.pass_over', 'if from > at { self.pass_over'),
        before('        if !self.block(b).clean { memory_clear(self.block_at(b) as usize', f'        shadow_state(self.block_at(b), BLOCK, {REST})\n'),
        after('        self.mixed = b\n', f'        shadow_state(self.block_at(b), BLOCK, {FREE})\n        shadow_state(self.block_at(b), MIXED_HEAD *% GRANULE, {HEAD})\n'),
        instead('                    put_word(self.block_at(b) +% hole.from *% GRANULE, 0)\n', f'                    shadow_state(self.block_at(b) +% hole.from *% GRANULE, GRANULE, {REST})\n                    put_word(self.block_at(b) +% hole.from *% GRANULE, 0)\n                    shadow_state(self.block_at(b) +% hole.from *% GRANULE, GRANULE, {FREE})\n'),
        before('            clear_run(start +% room.from *% GRANULE, start +% end *% GRANULE)\n', f'            shadow_state(start +% room.from *% GRANULE, (room.to - room.from) *% GRANULE, {REST})\n'),
        after('            self.fill_to(b, end)\n', f'            shadow_state(start +% room.from *% GRANULE, (room.to - room.from) *% GRANULE, {FREE})\n'),
        before('            self.block(b).sweep = end as u16\n        }\n        self.young', f'            shadow_state(start +% room.from *% GRANULE, (from - room.from) *% GRANULE, {REST})\n'),
        after('        self.young += (units *% cells *% GRANULE) as i64\n        let at = start +% from *% GRANULE\n', f'        shadow_state(at, units *% GRANULE, {HEAD})\n'),
        instead('        if self.is_stressed() || LATE != 0 { self.poison_mixed(b) }\n', '        self.poison_mixed(b)\n'),
        instead('                for word in 0..(end - start) *% 2 { put_word(at +% word *% 8, POISON) }\n', f'                shadow_state(at, (end - start) *% GRANULE, {FREE})\n'),
        after('        self.avail[class] = b\n', f'        shadow_state(self.block_at(b), BLOCK, {FREE})\n'),
        after('        if start == 0 { return 0 }\n', f'        shadow_state(self.block_at(start), n.n as u64 * BLOCK, {FREE})\n        shadow_state(self.block_at(start), size as u64, {HEAD})\n'),
        before('        if zeroed {\n            memory_clear(at as usize + old,', f'        shadow_state(at, size as u64, {HEAD})\n'),
        before('        if self.cycle.phase >= PURGE || n >= held { return }', f'        let whole = (size as u64 + 15) / 16 * 16\n        shadow_state(at + whole, held as u64 * BLOCK - whole, {FREE})\n'),
        before('        for b in start..start + n.n { self.block(b).state = FREE_BLOCK }\n', f'        shadow_state(self.block_at(start), n.n as u64 * BLOCK, {FREE})\n'),
        instead('            for word in 0..units * 2 { put_word(at + word * 8, POISON) }', f'            shadow_state(at, units * GRANULE, {FREE})'),
        instead('        self.block(b).fresh = FRESH_ALL\n        for i in', '        if self.is_stressed() { self.block(b).fresh = FRESH_ALL }\n        for i in'),
    ],
    'gc.dream': [
        before('use ', 'use day.raw\n'),
        instead('                if h.is_stressed() && LATE == 0 { h.poison(b) }', '                h.poison(b)'),
        after('                h.block(b).state = FREE_BLOCK\n', f'                raw.shadow_state(h.block_at(b), BLOCK, {FREE})\n'),
        instead('            h.sweep_mixed(b)\n', f'            h.sweep_mixed(b)\n            if h.block(b).state == FREE_BLOCK {{ raw.shadow_state(h.block_at(b), BLOCK, {FREE}) }}\n'),
        before('                for part in b..b + n {', f'                raw.shadow_state(h.block_at(b), n as u64 * BLOCK, {FREE})\n'),
    ],
    'mark.dream': [
        before('use ', 'use day.raw\n'),
        instead('(word_at(at) / 0x1_0000_0000) as u8 != FREE', '(raw.shadow_word(at) / 0x1_0000_0000) as u8 != FREE'),
        instead('(word_at(at) / 0x1_0000_0000) as u8 != FREE', '(raw.shadow_word(at) / 0x1_0000_0000) as u8 != FREE'),
        instead('(word_at(self.base +% (id - id % BLOCK_GRANULES + start) *% GRANULE)', '(raw.shadow_word(self.base +% (id - id % BLOCK_GRANULES + start) *% GRANULE)'),
    ],
    'passing.dream': [
        before('use ', 'use day.raw\n'),
        instead('let head = word_at(cell)\n        if !may_pass(head)', 'let head = raw.shadow_word(cell)\n        if !may_pass(head)'),
    ],
    'first_load.dream': [
        before('use ', 'use day.raw\n'),
        instead('            let head = word_at(at)\n', '            let head = raw.shadow_word(at)\n'),
    ],
    'buffer.dream': [
        before('use ', 'use day.raw\n'),
        instead('let kind = view.object.cell.kind', 'let kind = (raw.shadow_word(view.bits) >> 32) as u8'),
        instead('if (kind == TYPED_ARRAY ||', 'if !raw.shadow_alive(view.bits) { return }\n    if (kind == TYPED_ARRAY ||'),
    ],
    'json_text.dream': [
        before('use ', 'use day.raw\n'),
        instead('u64.from_le_bytes(load_at<[u8; 8]>(place(text) +% start as u64))', 'raw.shadow_word(place(text) +% start as u64)'),
    ],
    'builtin_function.dream': [
        instead('    let values = words_of(o.values())\n', '    let values = words_of(if is_bare { o.values() } else { Regs { at: outer }.values(0) })\n'),
    ],
    'bigint_ops.dream': [
        before('use ', 'use day.raw\n'),
        instead('small(a).cell.kind == STRING', '(raw.shadow_word(a.bits) >> 32) as u8 == STRING'),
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
