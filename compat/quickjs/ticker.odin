package quickjs

import "base:intrinsics"
import day "../../src"

TICK_NS :: 4_000_000
TICKS_IDLE :: 250
TICKER_STACK :: 256 << 10

Ticker :: struct { next, prev: ^Runtime, on, active: bool }

@(private = "file")
clock: struct { lock: day.Lock, wake: day.Signal, first: ^Runtime, thread: day.Thread, held, running, asleep, quit: bool, process: i32 }

ticker_start :: #force_inline proc "contextless" (rt: ^Runtime) {
	intrinsics.atomic_store(&rt.ticker.active, true)
	if intrinsics.expect(intrinsics.atomic_load(&clock.asleep), false) { ticker_wake() }
}

@(private = "file")
ticker_wake :: #force_no_inline proc "contextless" () {
	ticker_own()
	day.lock(&clock.lock)
	intrinsics.atomic_store(&clock.asleep, false)
	day.signal_all(&clock.wake)
	day.unlock(&clock.lock)
}

@(private = "file")
ticker_own :: proc "contextless" () {
	me := day.sys_process()
	for owner := intrinsics.atomic_load(&clock.process); owner != me; owner = intrinsics.atomic_load(&clock.process) {
		if owner >= 0 {
			if _, won := intrinsics.atomic_compare_exchange_strong(&clock.process, owner, -1); won {
				clock.lock, clock.wake = 0, 0
				clock.held, clock.running, clock.asleep, clock.quit = false, false, false, false
				intrinsics.atomic_store(&clock.process, me)
				return
			}
		}
		day.sys_yield()
	}
}

@(private = "file")
ticker_main :: proc "c" (_: rawptr) -> rawptr {
	day.lock(&clock.lock)
	idle := 0
	for !clock.quit {
		day.signal_wait(&clock.wake, &clock.lock, TICK_NS)
		idle += 1
		if ticker_poll() { idle = 0 }
		if idle < TICKS_IDLE { continue }
		if clock.first == nil { break }
		intrinsics.atomic_store(&clock.asleep, true)
		for intrinsics.atomic_load(&clock.asleep) && !clock.quit && !ticker_busy() { day.signal_wait(&clock.wake, &clock.lock, 0) }
		intrinsics.atomic_store(&clock.asleep, false)
		idle = 0
	}
	clock.running = false
	day.unlock(&clock.lock)
	return nil
}

@(private = "file")
ticker_busy :: proc "contextless" () -> bool {
	for rt := clock.first; rt != nil; rt = rt.ticker.next { if intrinsics.atomic_load(&rt.ticker.active) { return true } }
	return false
}

@(private = "file")
ticker_poll :: proc "contextless" () -> (busy: bool) {
	for rt := clock.first; rt != nil; rt = rt.ticker.next {
		if !intrinsics.atomic_load(&rt.ticker.active) { continue }
		day.interrupt_poll(rt.vm)
		busy = true
	}
	return
}

ticker_add :: proc "contextless" (rt: ^Runtime) {
	ticker_own()
	day.lock(&clock.lock)
	defer day.unlock(&clock.lock)
	if !clock.running {
		if clock.held { day.sys_thread_join(clock.thread) }
		clock.thread, clock.running = day.sys_thread_open(TICKER_STACK, ticker_main, nil)
		clock.held = clock.running
	}
	if rt.ticker.on { return }
	rt.ticker = {next = clock.first, on = true, active = rt.ticker.active}
	if clock.first != nil { clock.first.ticker.prev = rt }
	clock.first = rt
}

ticker_remove :: proc "contextless" (rt: ^Runtime) {
	t := &rt.ticker
	if !t.on { return }
	ticker_own()
	day.lock(&clock.lock)
	if t.prev != nil { t.prev.ticker.next = t.next } else { clock.first = t.next }
	if t.next != nil { t.next.ticker.prev = t.prev }
	t.on = false
	if clock.first == nil && intrinsics.atomic_load(&clock.asleep) {
		intrinsics.atomic_store(&clock.asleep, false)
		day.signal_all(&clock.wake)
	}
	day.unlock(&clock.lock)
}

@(export, link_name = "day_quickjs_unload")
ticker_unload :: proc "c" () {
	if intrinsics.atomic_load(&clock.process) != day.sys_process() { return }
	day.lock(&clock.lock)
	held := clock.held
	clock.quit, clock.held = true, false
	day.signal_all(&clock.wake)
	day.unlock(&clock.lock)
	if held { day.sys_thread_join(clock.thread) }
	clock.quit = false
}
