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
    let libraries: &[&str] = match kind {
        _ if !windows => &["m", "dl", "pthread"],
        "static" => &["synchronization", "bcrypt"],
        _ => &[],
    };
    for library in libraries {
        println!("cargo::rustc-link-lib={library}");
    }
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
    println!("cargo::rerun-if-changed=build.rs");
    if env::var_os("CARGO_CFG_MIRI").is_some() {
        return;
    }
    if let Some(dir) = env::var_os("DAY_LIB_DIR") {
        let dir = PathBuf::from(dir);
        println!("cargo::rerun-if-changed={}", dir.display());
        return link(&dir);
    }
    let get = |name: &str| env::var(name).unwrap_or_default();
    if get("TARGET") != get("HOST") {
        fail(format!("Day is built for the machine it is built on, not for {}.\nBuild it there with ./build.sh lib and set DAY_LIB_DIR to the directory with libday.a.", get("TARGET")));
    }
    let root = Path::new(&get("CARGO_MANIFEST_DIR")).join("../..");
    let Ok(root) = root.canonicalize() else { fail("the Day repository was not found") };
    if !root.join("build.sh").is_file() {
        fail(format!("{} is not the Day repository.\nSet DAY_LIB_DIR to a directory with libday.a.", root.display()));
    }
    if !on_path("odin") {
        fail("Day is written in Odin, and no `odin` is on PATH.\nInstall it with tools/setup-linux.sh or from https://odin-lang.org,\nor set DAY_LIB_DIR to a directory with a libday.a built by ./build.sh lib.");
    }
    for path in ["src", "lib", "build.sh"] {
        println!("cargo::rerun-if-changed={}", root.join(path).display());
    }
    let mode = env::var("DAY_LIB_MODE").unwrap_or_else(|_| "lib".into());
    let cpu = env::var("DAY_CPU").unwrap_or_else(|_| baseline(&get("CARGO_CFG_TARGET_OS"), &get("CARGO_CFG_TARGET_ARCH")).into());
    let out = Path::new(&get("OUT_DIR")).join("day");
    match Command::new("sh").arg("build.sh").arg(&mode).arg(&out).env("DAY_CPU", cpu).current_dir(&root).output() {
        Ok(output) if output.status.success() => link(&out),
        Ok(output) => fail(format!("./build.sh {mode} failed:\n{}{}", String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr))),
        Err(error) => fail(format!("./build.sh {mode} did not start: {error}")),
    }
}
