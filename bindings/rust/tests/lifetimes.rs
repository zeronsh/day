#![cfg(not(miri))]

use std::path::{Path, PathBuf};
use std::process::Command;

const CASES: &[(&str, &str, &str, &str)] = &[
    ("a value outlives its visit", "E0521", "let mut kept = None; vm.enter(|scope| { let _ = scope.global(); BAD; kept = None::<Value>; });", "kept = Some(scope.global())"),
    ("a value is returned from a visit", "", "vm.enter(|scope| { let _ = scope.global(); BAD; });", "return scope.global()"),
    ("a value enters another VM", "E0521", "let mut other = Vm::new().unwrap(); vm.enter(|a| { let mine = a.object().unwrap(); other.enter(|b| { let o = b.object().unwrap(); let _ = mine.is_array(a); BAD; let _ = o; }); });", "o.set(b, \"x\", mine).unwrap()"),
    ("values of two VMs share a call", "E0521", "let mut other = Vm::new().unwrap(); vm.enter(|a| { let mine = a.object().unwrap(); other.enter(|b| { let f = b.eval(\"\", \"x => x\").unwrap(); let _ = mine.is_array(a); BAD; let _ = f; }); });", "f.call(b, &[f, mine][..]).unwrap()"),
    ("a nested value outlives its scope", "E0521", "vm.enter(|scope| { let mut kept = scope.null(); scope.nested(|inner| { let v = inner.object().unwrap(); BAD; let _ = v; }); kept = scope.null(); let _ = kept; });", "kept = v"),
    ("the outer scope is used inside a nested one", "E0502", "vm.enter(|scope| { let list = scope.array(&[]).unwrap(); scope.nested(|inner| { list.set(inner, 0, 1).unwrap(); BAD; }); });", "let _ = scope.object()"),
    ("a value moves to another thread", "E0277", "vm.enter(|scope| { let v = scope.global(); std::thread::scope(|threads| { threads.spawn(|| { BAD; }); }); let _ = v; });", "let _ = &v"),
    ("a scope moves to another thread", "E0277", "vm.enter(|scope| { std::thread::scope(|threads| { threads.spawn(|| { BAD; }); }); let _ = scope; });", "let _ = &scope"),
    ("a function captures a value", "E0277", "vm.enter(|scope| { let v = scope.global(); scope.function(\"f\", move |_, ()| { BAD; Ok(1) }).unwrap(); let _ = v; });", "let _ = &v"),
    ("a function captures what must stay on its thread", "E0277", "let rc = std::rc::Rc::new(1); vm.enter(|scope| { let rc = rc.clone(); scope.function(\"f\", move |_, ()| { BAD; Ok(1) }).unwrap(); });", "let _ = &rc"),
    ("a function keeps an argument", "E0521", "vm.enter(|scope| { scope.raw_function(\"f\", 1, |scope, args| { thread_local!(static KEPT: std::cell::Cell<Option<Value<'static>>> = const { std::cell::Cell::new(None) }); KEPT.with(|_kept| { BAD; }); let _ = args.this(); Ok(scope.undefined()) }).unwrap(); });", "_kept.set(Some(args.this()))"),
    ("bytes are held while a script runs", "E0502", "vm.enter(|scope| { let b = Bytes(vec![1; 8]).into_js(scope).unwrap(); let bytes = b.bytes(scope).unwrap(); BAD; bytes[0] = 1; });", "scope.eval(\"\", \"\").unwrap()"),
    ("host data outlives its visit", "E0521", "let mut kept: Option<&Vec<u8>> = None; vm.enter(|scope| { let o = scope.host(vec![1u8]).unwrap(); let h: Host<Vec<u8>> = o.to(scope).unwrap(); BAD; let _ = h.data(); }); kept = None; let _ = kept;", "kept = Some(h.data())"),
    ("a conversion that keeps a value says it keeps none", "", "struct Kept<'s>(Value<'s>); impl<'s> FromJs<'s> for Kept<'s> { const OWNED: Owned<Self> = { let mut said = Owned::NO; BAD; said }; fn from_js(_: &Scope<'s>, value: Value<'s>) -> Result<Self> { Ok(Kept(value)) } }", "said = Owned::YES"),
    ("a conversion takes the word of another", "", "struct Kept<'s>(Value<'s>); impl<'s> FromJs<'s> for Kept<'s> { const OWNED: Owned<Self> = { let mut said = Owned::NO; BAD; said }; fn from_js(_: &Scope<'s>, value: Value<'s>) -> Result<Self> { Ok(Kept(value)) } }", "said = Owned::<Kept<'static>>::YES"),
    ("a VM is entered while it is visited", "E0499", "let mut again = || { vm.enter(|_| ()) }; again(); vm.enter(|_| { BAD; });", "again()"),
    ("a VM is dropped while it is visited", "E0505", "vm.enter(|_| { BAD; });", "drop(vm)"),
    ("a VM is shared between threads", "E0277", "fn sent<T: Send>(_: &T) {} fn shared<T: Sync>(_: &T) {} sent(&vm); BAD;", "shared(&vm)"),
    ("a future captures a value", "E0277", "vm.enter(|scope| { let v = scope.global(); scope.spawn(async move { BAD; Ok(1) }).unwrap(); let _ = v; });", "let _ = &v"),
];

fn library() -> (PathBuf, PathBuf) {
    let deps = std::env::current_exe().unwrap().parent().unwrap().to_path_buf();
    let newest = std::fs::read_dir(&deps)
        .unwrap()
        .filter_map(|entry| entry.ok().map(|entry| entry.path()))
        .filter(|path| path.file_name().is_some_and(|name| name.to_string_lossy().starts_with("libday-")) && path.extension().is_some_and(|end| end == "rlib"))
        .max_by_key(|path| path.metadata().and_then(|data| data.modified()).ok())
        .unwrap();
    (deps, newest)
}

fn compile(deps: &Path, library: &Path, index: usize, source: &str) -> String {
    let dir = Path::new(env!("CARGO_TARGET_TMPDIR"));
    let file = dir.join(format!("case{index}.rs"));
    std::fs::write(&file, format!("#![allow(warnings)]\nuse day::*;\nfn main() {{\nlet mut vm = Vm::new().unwrap();\n{source}\n}}")).unwrap();
    let output = Command::new(std::env::var_os("RUSTC").unwrap_or("rustc".into()))
        .args(["--edition", "2021", "--emit=metadata", "--crate-name", "case", "--out-dir"])
        .arg(dir.join(format!("case{index}")))
        .arg("-L")
        .arg(format!("dependency={}", deps.display()))
        .arg("--extern")
        .arg(format!("day={}", library.display()))
        .arg(&file)
        .output()
        .unwrap();
    if output.status.success() { String::new() } else { String::from_utf8_lossy(&output.stderr).into_owned() }
}

#[test]
fn misuse_does_not_compile() {
    let (deps, library) = library();
    std::thread::scope(|threads| {
        for (index, (name, code, source, bad)) in CASES.iter().enumerate() {
            let (deps, library) = (&deps, &library);
            threads.spawn(move || {
                let fine = compile(deps, library, index * 2, &source.replace("BAD", "()"));
                assert!(fine.is_empty(), "{name}: the correct version does not compile\n{fine}");
                let errors = compile(deps, library, index * 2 + 1, &source.replace("BAD", bad));
                assert!(errors.starts_with("error"), "{name}: compiles");
                assert!(errors.contains(&format!("error[{code}]")) || code.is_empty() && errors.contains("lifetime"), "{name}: expected {code}\n{errors}");
            });
        }
    });
}
