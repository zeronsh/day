use std::{env, fs, path::Path};

fn main() {
    let out = env::var("OUT_DIR").unwrap();
    let target = env::var("TARGET").unwrap();
    let library = env::var("DAY_QUICKJS_LIB").expect("DAY_QUICKJS_LIB names the folder with the layer's libquickjs.a");
    let bundled = Path::new("src/bindings").join(format!("{target}.rs"));
    let bindings = Path::new(&out).join("bindings.rs");
    if env::var_os("CARGO_FEATURE_BINDGEN").is_some() {
        fs::copy(bundled, bindings).unwrap();
    } else {
        fs::write(bindings, format!("macro_rules! bindings_env {{ (\"TARGET\") => {{ \"{target}\" }}; }}")).unwrap();
    }
    cc::Build::new().file("prefix.c").opt_level(3).compile("day_prefix");
    println!("cargo:rustc-link-search=native={library}");
    let kind = if env::var_os("DAY_QUICKJS_SHARED").is_some() { "dylib" } else { "static" };
    println!("cargo:rustc-link-lib={kind}=quickjs");
    println!("cargo:rustc-link-lib=m");
    println!("cargo:rerun-if-env-changed=DAY_QUICKJS_LIB");
    println!("cargo:rerun-if-env-changed=DAY_QUICKJS_SHARED");
    if kind == "static" {
        println!("cargo:rerun-if-changed={library}/libquickjs.a");
    }
    println!("cargo:rerun-if-changed=prefix.c");
    println!("cargo:rerun-if-changed=build.rs");
}
