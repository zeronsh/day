use std::{
    path::PathBuf,
    time::{Duration, Instant},
};

use crossbeam_channel::{Receiver, Sender, unbounded};
use nsh_core::{
    ApproxTextEngine, MountBatch, MountItem, NodeId, Size, ViewKind,
    geometry::{point, px},
};
use nsh_engine::{Bundle, Engine, EngineConfig, MountSink};

enum Seen {
    Batch(Instant, usize, Vec<NodeId>),
    Frame,
}

struct Sink(Sender<Seen>);

impl MountSink for Sink {
    fn submit(&self, batch: MountBatch) {
        let scrolls = batch
            .items
            .iter()
            .filter_map(|item| match item {
                MountItem::Create { id, kind: ViewKind::Scroll } => Some(*id),
                _ => None,
            })
            .collect();
        let _ = self.0.send(Seen::Batch(Instant::now(), batch.items.len(), scrolls));
    }

    fn request_frame(&self) {
        let _ = self.0.send(Seen::Frame);
    }
}

fn memory() -> (f64, f64, f64) {
    let mut usage: libc::rusage = unsafe { std::mem::zeroed() };
    unsafe { libc::getrusage(libc::RUSAGE_SELF, &mut usage) };
    let unit = if cfg!(target_os = "macos") { 1048576.0 } else { 1024.0 };
    let peak = usage.ru_maxrss as f64 / unit;
    let (mut resident, mut private) = (0.0, 0.0);
    if let Ok(text) = std::fs::read_to_string("/proc/self/smaps_rollup") {
        for line in text.lines() {
            let mut parts = line.split_whitespace();
            let (name, value) = (parts.next().unwrap_or(""), parts.next().and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.0));
            match name {
                "Rss:" => resident = value / 1024.0,
                "Private_Clean:" | "Private_Dirty:" => private += value / 1024.0,
                _ => {}
            }
        }
    }
    (resident, private, peak)
}

fn cpu() -> f64 {
    let mut time: libc::timespec = unsafe { std::mem::zeroed() };
    unsafe { libc::clock_gettime(libc::CLOCK_PROCESS_CPUTIME_ID, &mut time) };
    time.tv_sec as f64 * 1e3 + time.tv_nsec as f64 / 1e6
}

fn settle(seen: &Receiver<Seen>, engine: &Engine, until: Instant, scrolls: &mut Vec<NodeId>) -> (u32, usize) {
    let (mut batches, mut items) = (0, 0);
    let period = Duration::from_micros(16_667);
    let mut next = Instant::now() + period;
    let mut asked = false;
    while Instant::now() < until {
        match seen.recv_deadline(next.min(until)) {
            Ok(Seen::Batch(_, n, mut found)) => {
                batches += 1;
                items += n;
                scrolls.append(&mut found);
            }
            Ok(Seen::Frame) => asked = true,
            Err(_) => {
                next += period;
                if asked {
                    asked = false;
                    engine.control().frame();
                }
            }
        }
    }
    (batches, items)
}

fn sets() -> Vec<nsh_core::element::description::SetDescription> {
    nsh_base::registry().sets().into_iter().map(Into::into).collect()
}

fn main() {
    let begun = Instant::now();
    let args: Vec<String> = std::env::args().collect();
    match args.get(1).map(String::as_str) {
        Some("bundle") => {
            let bundle = nsh_bundler::bundle(&nsh_bundler::BundleOptions {
                entry: PathBuf::from(&args[2]),
                minify: true,
                split: false,
                ui_sets: sets(),
                ..Default::default()
            })
            .unwrap();
            std::fs::write(&args[3], bundle.code).unwrap();
        }
        Some("compile") => {
            let source = std::fs::read_to_string(&args[2]).unwrap();
            let begun = Instant::now();
            let code = nsh_js::compile_bytecode_with(&source, true, &sets()).unwrap();
            println!("{{\"compile\":{:.3},\"source\":{},\"stored\":{}}}", begun.elapsed().as_secs_f64() * 1e3, source.len(), code.len());
            std::fs::write(&args[3], code).unwrap();
        }
        Some("run") => run(begun, &args),
        _ => {
            eprintln!("usage: nsh-measure bundle App.tsx out.js | compile out.js out.bin | run out.bin seconds scrolls");
            std::process::exit(2);
        }
    }
}

fn run(begun: Instant, args: &[String]) {
    let code = std::fs::read(&args[2]).unwrap();
    let seconds: f64 = args[3].parse().unwrap();
    let steps: u32 = args[4].parse().unwrap();
    let empty = memory();
    let mut config = EngineConfig::new(nsh_engine::App::Js(unsafe { Bundle::bytecode(code) }));
    config.viewport = Size::new(px(1280.0), px(800.0));
    config.ui_sets = vec![nsh_base::registry()];
    config.content_culling = true;
    let (sender, seen) = unbounded();
    let engine = Engine::start(config, || ApproxTextEngine, Sink(sender)).unwrap();
    let mut scrolls = Vec::new();
    let (first, items) = loop {
        match seen.recv_timeout(Duration::from_secs(20)) {
            Ok(Seen::Batch(at, items, mut found)) if items > 0 => {
                scrolls.append(&mut found);
                break (at, items);
            }
            Ok(_) => {}
            Err(_) => panic!("no first frame"),
        }
    };
    let first_cpu = cpu();
    settle(&seen, &engine, Instant::now() + Duration::from_secs_f64(seconds), &mut scrolls);
    let (idle, idle_cpu) = (memory(), cpu());
    let mut frames = Vec::new();
    let mut y = 0.0f32;
    for _ in 0..steps {
        y += 24.0;
        let sent = Instant::now();
        for id in &scrolls {
            engine.control().scroll(*id, point(px(0.0), px(y)), u32::MAX);
        }
        engine.control().frame();
        let (done, wait) = unbounded();
        engine.control().flush(move |_| {
            let _ = done.send(());
        });
        wait.recv_timeout(Duration::from_secs(20)).unwrap();
        frames.push(sent.elapsed().as_secs_f64() * 1e3);
        while let Ok(event) = seen.try_recv() {
            if let Seen::Batch(_, _, mut found) = event {
                scrolls.append(&mut found);
            }
        }
        scrolls.truncate(8);
    }
    let scrolled_cpu = cpu() - idle_cpu;
    let scrolled = memory();
    settle(&seen, &engine, Instant::now() + Duration::from_secs_f64(seconds), &mut scrolls);
    let last = memory();
    frames.sort_by(f64::total_cmp);
    let at = |q: f64| frames.get(((frames.len() as f64 - 1.0) * q) as usize).copied().unwrap_or(0.0);
    println!(
        "{{\"first\":{:.3},\"firstCpu\":{:.3},\"items\":{},\"empty\":{:.2},\"resident\":{:.2},\"private\":{:.2},\"scrolls\":{},\"p50\":{:.4},\"p99\":{:.4},\"worst\":{:.4},\"scrollCpu\":{:.3},\"scrolled\":{:.2},\"after\":{:.2},\"afterPrivate\":{:.2},\"peak\":{:.2}}}",
        (first - begun).as_secs_f64() * 1e3, first_cpu, items, empty.0, idle.0, idle.1, scrolls.len(), at(0.5), at(0.99), at(1.0), scrolled_cpu, scrolled.0, last.0, last.1, last.2
    );
    std::process::exit(0);
}
