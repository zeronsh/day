use std::env;
use std::fmt::Display;
use std::path::{Path, PathBuf};
use std::process::{exit, Command};

fn fail(message: impl Display) -> ! {
    eprintln!("\nerror: cannot build libday\n{message}\n");
    exit(1)
}

fn on_path(program: &str) -> bool {
    env::var_os("PATH").is_some_and(|path| env::split_paths(&path).any(|dir| dir.join(program).is_file()))
}

fn link(dir: &Path) {
    let has = |name: &str| dir.join(name).is_file();
    let kind = if has("libday.a") {
        "static"
    } else if has("libday.so") || has("libday.dylib") || has("day.lib") {
        "dylib"
    } else {
        fail(format!("{} holds no libday.a, libday.so, libday.dylib or day.lib", dir.display()))
    };
    let mut dir = dir.to_path_buf();
    if kind == "static" {
        let alone = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join("static");
        let copied = std::fs::create_dir_all(&alone).and_then(|()| std::fs::copy(dir.join("libday.a"), alone.join("libday.a")));
        if let Err(error) = copied {
            fail(format!("copying {}/libday.a: {error}", dir.display()));
        }
        dir = alone;
    }
    println!("cargo::rustc-link-search=native={}", dir.display());
    println!("cargo::rustc-link-lib={kind}=day");
    let windows = env::var("CARGO_CFG_TARGET_OS").is_ok_and(|os| os == "windows");
    let musl = env::var("CARGO_CFG_TARGET_ENV").is_ok_and(|env| env == "musl");
    let libraries: &[&str] = match kind {
        _ if musl => &[],
        _ if !windows => &["m", "dl", "pthread"],
        "static" => &["synchronization", "bcrypt"],
        _ => &[],
    };
    for library in libraries {
        println!("cargo::rustc-link-lib={library}");
    }
}

const ROUNDS: [u32; 64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74,
    0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da, 0x983e5152, 0xa831c66d,
    0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e,
    0x92722c85, 0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070, 0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5,
    0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

fn sha256(bytes: &[u8]) -> String {
    let mut state: [u32; 8] = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19];
    let mut padded = bytes.to_vec();
    padded.push(0x80);
    padded.resize((bytes.len() + 9).next_multiple_of(64) - 8, 0);
    padded.extend((bytes.len() as u64 * 8).to_be_bytes());
    for block in padded.chunks_exact(64) {
        let mut w = [0u32; 64];
        for (to, from) in w.iter_mut().zip(block.chunks_exact(4)) {
            *to = u32::from_be_bytes([from[0], from[1], from[2], from[3]]);
        }
        for i in 16..64 {
            let (a, b) = (w[i - 15], w[i - 2]);
            let low = a.rotate_right(7) ^ a.rotate_right(18) ^ (a >> 3);
            let high = b.rotate_right(17) ^ b.rotate_right(19) ^ (b >> 10);
            w[i] = w[i - 16].wrapping_add(low).wrapping_add(w[i - 7]).wrapping_add(high);
        }
        let [mut a, mut b, mut c, mut d, mut e, mut f, mut g, mut h] = state;
        for i in 0..64 {
            let high = e.rotate_right(6) ^ e.rotate_right(11) ^ e.rotate_right(25);
            let one = h.wrapping_add(high).wrapping_add(e & f ^ !e & g).wrapping_add(ROUNDS[i]).wrapping_add(w[i]);
            let low = a.rotate_right(2) ^ a.rotate_right(13) ^ a.rotate_right(22);
            let two = low.wrapping_add(a & b ^ a & c ^ b & c);
            (h, g, f, e, d, c, b, a) = (g, f, e, d.wrapping_add(one), c, b, a, one.wrapping_add(two));
        }
        for (to, from) in state.iter_mut().zip([a, b, c, d, e, f, g, h]) {
            *to = to.wrapping_add(from);
        }
    }
    state.iter().map(|word| format!("{word:08x}")).collect()
}

fn sources(root: &Path, engine: &str) -> Option<Vec<String>> {
    let (dirs, kinds): (&[&str], &[&str]) = if engine == "dream" { (&["engine"], &["c", "data", "dream", "h"]) } else { (&["lib", "src"], &["odin"]) };
    let mut files = Vec::new();
    for dir in dirs {
        let names = std::fs::read_dir(root.join(dir)).ok()?.filter_map(|entry| entry.ok()?.file_name().into_string().ok());
        files.extend(names.filter(|name| name.rsplit_once('.').is_some_and(|(stem, kind)| !stem.is_empty() && kinds.contains(&kind))).map(|name| format!("{dir}/{name}")));
    }
    files.sort();
    Some(files)
}

fn source_hash(root: &Path, engine: &str) -> Option<String> {
    let mut lines = String::new();
    for file in sources(root, engine)? {
        let mut text = std::fs::read(root.join(&file)).ok()?;
        text.retain(|&byte| byte != b'\r');
        lines += &format!("{file} {}\n", sha256(&text));
    }
    Some(sha256(lines.as_bytes()))
}

fn prebuilt(name: &str) -> Option<&'static str> {
    include_str!("prebuilt.txt").lines().find_map(|line| line.strip_prefix(name)?.strip_prefix(' '))
}

fn platform() -> Option<&'static str> {
    let get = |name: &str| env::var(name).unwrap_or_default();
    Some(match (&*get("CARGO_CFG_TARGET_OS"), &*get("CARGO_CFG_TARGET_ARCH"), &*get("CARGO_CFG_TARGET_ENV")) {
        ("macos", "aarch64", _) => "macos-arm64",
        ("macos", "x86_64", _) => "macos-amd64",
        ("linux", "aarch64", "gnu") if get("CARGO_CFG_TARGET_ENDIAN") == "little" => "linux-arm64",
        ("linux", "x86_64", "gnu") if get("CARGO_CFG_TARGET_POINTER_WIDTH") == "64" => "linux-amd64",
        ("linux", "aarch64", "musl") => "linux-arm64-musl",
        ("linux", "x86_64", "musl") => "linux-amd64-musl",
        ("windows", "x86_64", "msvc") => "windows-amd64",
        _ => return None,
    })
}

fn download(root: &Path, engine: &str, target: &str) -> Result<PathBuf, String> {
    let platform = platform().ok_or_else(|| format!("There is no prebuilt library for {target}."))?;
    if prebuilt("engine").unwrap_or("odin") != engine {
        return Err(format!("This version has no prebuilt library of the engine in {engine}."));
    }
    let parts = match prebuilt(platform) {
        Some(sum) => vec![("libday.a", format!("libday-{platform}.a"), sum)],
        None => ["lib", "dll"].iter().filter_map(|kind| Some((if *kind == "lib" { "day.lib" } else { "day.dll" }, format!("libday-{platform}.{kind}"), prebuilt(&format!("{platform}.{kind}"))?))).collect(),
    };
    if parts.is_empty() {
        return Err(format!("This version has no prebuilt library for {target}."));
    }
    if source_hash(root, engine).as_deref() != prebuilt("source") {
        return Err("The engine source differs from the last release, so its prebuilt library does not fit.".into());
    }
    let dir = PathBuf::from(env::var_os("OUT_DIR").unwrap()).join(format!("prebuilt-{engine}"));
    std::fs::create_dir_all(&dir).map_err(|error| format!("{}: {error}", dir.display()))?;
    for (name, asset, sum) in parts {
        fetch(&dir.join(name), &asset, sum)?;
    }
    Ok(dir)
}

fn fetch(file: &Path, asset: &str, sum: &str) -> Result<(), String> {
    let good = || std::fs::read(file).is_ok_and(|bytes| sha256(&bytes) == sum);
    if good() {
        return Ok(());
    }
    let base = env::var("DAY_DOWNLOAD").unwrap_or_else(|_| format!("https://github.com/zeronsh/day/releases/download/v{}", env!("CARGO_PKG_VERSION")));
    let url = format!("{base}/{asset}");
    let said = match Command::new("curl").args(["-sSfL", "--retry", "3", "-o"]).arg(file).arg(&url).output() {
        Ok(output) if output.status.success() => None,
        Ok(output) => Some(String::from_utf8_lossy(&output.stderr).trim().to_string()),
        Err(error) => Some(format!("curl did not start: {error}")),
    };
    if let Some(said) = said {
        return Err(format!("Downloading {url} failed: {said}"));
    }
    if !good() {
        let _ = std::fs::remove_file(file);
        return Err(format!("{url} does not match its checksum."));
    }
    Ok(())
}

fn baseline(os: &str, arch: &str) -> &'static str {
    match (os, arch) {
        (_, "x86_64") => "x86-64-v2",
        ("macos", _) => "apple-m1",
        _ => "generic",
    }
}

fn main() {
    println!("cargo::rerun-if-env-changed=DAY_LIB_DIR");
    println!("cargo::rerun-if-env-changed=DAY_LIB_MODE");
    println!("cargo::rerun-if-env-changed=DAY_CPU");
    println!("cargo::rerun-if-env-changed=DAY_DOWNLOAD");
    println!("cargo::rerun-if-env-changed=DAY_FROM_SOURCE");
    println!("cargo::rerun-if-env-changed=DAY_ENGINE");
    println!("cargo::rerun-if-env-changed=DREAM");
    println!("cargo::rerun-if-changed=build.rs");
    println!("cargo::rerun-if-changed=prebuilt.txt");
    if env::var_os("CARGO_CFG_MIRI").is_some() {
        return;
    }
    if let Some(dir) = env::var_os("DAY_LIB_DIR") {
        let dir = PathBuf::from(dir);
        println!("cargo::rerun-if-changed={}", dir.display());
        return link(&dir);
    }
    let get = |name: &str| env::var(name).unwrap_or_default();
    let root = Path::new(&get("CARGO_MANIFEST_DIR")).join("../..");
    let Ok(root) = root.canonicalize() else { fail("the Day repository was not found") };
    if !root.join("build.sh").is_file() {
        fail(format!("{} is not the Day repository.\nSet DAY_LIB_DIR to a directory with libday.a.", root.display()));
    }
    let engine = env::var("DAY_ENGINE").unwrap_or_else(|_| prebuilt("engine").unwrap_or("odin").into());
    let watched = match &*engine {
        "odin" => vec!["src".into(), "lib".into()],
        "dream" => sources(&root, &engine).unwrap_or_default().into_iter().chain(["engine/build.sh".into(), "engine/objects.sh".into()]).collect(),
        other => fail(format!("DAY_ENGINE is {other:?}, it has to be odin or dream")),
    };
    for path in watched.iter().map(String::as_str).chain(["build.sh"]) {
        println!("cargo::rerun-if-changed={}", root.join(path).display());
    }
    let own = ["DAY_FROM_SOURCE", "DAY_LIB_MODE", "DAY_CPU"].iter().any(|name| env::var_os(name).is_some());
    let missing = if own {
        "A build from source was asked for.".into()
    } else {
        match download(&root, &engine, &get("TARGET")) {
            Ok(dir) => return link(&dir),
            Err(reason) => reason,
        }
    };
    if get("TARGET") != get("HOST") {
        fail(format!("{missing}\nFrom source, Day is built for the machine it is built on, not for {}.\nBuild it there with ./build.sh lib and set DAY_LIB_DIR to the directory with libday.a.", get("TARGET")));
    }
    let (compiler, from) = if engine == "dream" { (env::var("DREAM").unwrap_or_else(|_| "dream".into()), "") } else { ("odin".into(), ", from https://odin-lang.org") };
    if !on_path(&compiler) {
        fail(format!("{missing}\nBuilding it from source needs `{compiler}` on PATH{from}.\nOr set DAY_LIB_DIR to a directory with a libday.a."));
    }
    let mode = env::var("DAY_LIB_MODE").unwrap_or_else(|_| "lib".into());
    let out = Path::new(&get("OUT_DIR")).join("day");
    let mut build = Command::new("sh");
    build.arg("build.sh").arg(&mode).arg(&out).env("DAY_ENGINE", &engine).current_dir(&root);
    if engine == "odin" && env::var_os("DAY_CPU").is_none() {
        build.env("DAY_CPU", baseline(&get("CARGO_CFG_TARGET_OS"), &get("CARGO_CFG_TARGET_ARCH")));
    }
    match build.output() {
        Ok(output) if output.status.success() => link(&out),
        Ok(output) => fail(format!("./build.sh {mode} failed:\n{}{}", String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr))),
        Err(error) => fail(format!("./build.sh {mode} did not start: {error}")),
    }
}
