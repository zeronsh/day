package day

import "core:slice"

OP_STATS :: #config(DAY_OP_STATS, false)
OP_STATS_FD :: 3
OP_COVERAGE :: #config(DAY_OP_COVERAGE, false)

when OP_COVERAGE {
	foreign { day_op_seen: [^]u8 }
}

when OP_STATS {
	op_triples: [1 << 24]u64
	op_trail: u32
}

op_record :: #force_inline proc "contextless" (op: u8) {
	when OP_STATS {
		op_trail = (op_trail << 8 | u32(op)) & 0xff_ffff
		op_triples[op_trail] += 1
	}
	when OP_COVERAGE { if day_op_seen != nil { day_op_seen[op] = 1 } }
}

op_stats_write :: proc() {
	when TIER { tier_report() }
	when OP_STATS { sys_write(OP_STATS_FD, string(slice.to_bytes(op_triples[:]))) }
}
