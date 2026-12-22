package quickjs

import "base:intrinsics"
import "core:time"
import day "../../src"

PRESS_STEP :: 16 << 20
PRESS_STEP_MAX :: 1 << 30
PRESS_SAMPLE :: 4 << 20
PRESS_EVERY :: 1024
PRESS_FIRST :: 16
PRESS_REST :: 50

Pressure :: struct { until, every, made, finalized: int, base, before, seen, step, resident, waited, each: int, rested: i64, running: bool }

foreign {
	day_quickjs_resident :: proc "c" () -> uint ---
	day_quickjs_spare    :: proc "c" () -> uint ---
}

@(private = "file")
host_bytes :: proc "contextless" (rt: ^Runtime) -> int {
	h := &rt.vm.heap
	rt.pressure.resident = int(day_quickjs_resident())
	return rt.pressure.resident == 0 ? 0 : max(rt.pressure.resident - int(day_quickjs_spare()) - h.live - h.external - h.young, 1)
}

pressure_note :: #force_inline proc "contextless" (rt: ^Runtime) {
	rt.pressure.until -= 1
	if intrinsics.expect(rt.pressure.until < 0, false) { pressure_sample(rt) }
}

@(private = "file")
pressure_sample :: #force_no_inline proc "contextless" (rt: ^Runtime) {
	p := &rt.pressure
	if p.running {
		p.made += 1
		p.until = 0
		if day.gc_press(rt.vm, false) {
			pressure_end(rt)
		}
		return
	}
	made := p.every
	started := time.tick_now()._nsec
	if started < p.rested && (p.waited + made) * p.each < PRESS_STEP && int(day_quickjs_resident()) - p.resident < PRESS_STEP {
		p.waited += made
		p.every = min(made, PRESS_FIRST)
		p.until = min(made, PRESS_FIRST) - 1
		return
	}
	made += p.waited
	p.waited = 0
	p.made += made
	host := host_bytes(rt)
	p.rested = started + (time.tick_now()._nsec - started) * PRESS_REST
	if host == 0 {
		p.until = max(int)
		return
	}
	if p.base == 0 { p.base, p.seen, p.step = host, host, PRESS_STEP }
	each := max(host - p.seen, 0) / made
	p.seen, p.base, p.each = host, min(p.base, host), each
	p.every = min(made * 2, PRESS_EVERY, each == 0 ? PRESS_EVERY : max(PRESS_SAMPLE / each, 1))
	p.until = p.every - 1
	if host - p.base >= max(p.step, rt.vm.heap.live) {
		p.before, p.finalized, p.until = host, rt.finalizers_run, 0
		p.running = !day.gc_press(rt.vm, true)
		if !p.running { pressure_end(rt) }
	}
}

@(private = "file")
pressure_end :: proc "contextless" (rt: ^Runtime) {
	p := &rt.pressure
	host := max(host_bytes(rt), 1)
	useful := p.before - host >= (p.before - p.base) / 4 || (rt.finalizers_run - p.finalized) * 2 >= p.made
	p.step = useful ? PRESS_STEP : min(p.step * 2, PRESS_STEP_MAX)
	p.base, p.seen, p.made, p.running = host, host, 0, false
	p.every, p.until = PRESS_FIRST, PRESS_FIRST - 1
}
