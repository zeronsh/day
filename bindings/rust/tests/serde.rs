#![cfg(feature = "serde")]

use day::*;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Serialize, Deserialize, Debug, PartialEq, Clone)]
enum Shape {
    Empty,
    Circle(f64),
    Line(i32, i32),
    Named { name: String, sides: u8 },
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Clone)]
struct Plugin {
    name: String,
    version: (u32, u32),
    enabled: bool,
    ratio: f32,
    big: u64,
    negative: i64,
    parent: Option<Box<Plugin>>,
    shapes: Vec<Shape>,
    tags: BTreeMap<String, Option<i32>>,
    numbers: BTreeMap<u16, char>,
    #[serde(default)]
    extra: Vec<u8>,
}

fn plugin() -> Plugin {
    let base = Plugin {
        name: "b\u{e9}ta\0".into(),
        version: (1, u32::MAX),
        enabled: true,
        ratio: 0.5,
        big: u64::MAX,
        negative: i64::MIN,
        parent: None,
        shapes: vec![Shape::Empty, Shape::Circle(1.0), Shape::Line(-1, 2), Shape::Named { name: "x".into(), sides: 3 }],
        tags: BTreeMap::from([("__proto__".into(), Some(1)), ("b".into(), None)]),
        numbers: BTreeMap::from([(7, 'q'), (65535, '\u{1f600}')]),
        extra: vec![1, 2, 255],
    };
    Plugin { parent: Some(Box::new(base.clone())), ..base }
}

#[test]
fn round_trips() {
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let value = Serde(plugin()).into_js(scope)?;
        assert_eq!(value.to::<Serde<Plugin>>(scope)?.0, plugin());
        scope.set("plugin", value)?;
        let text = scope.eval("a", "JSON.stringify(plugin.shapes) + typeof plugin.big + plugin.tags.b + plugin.numbers[65535]")?.to::<String>(scope)?;
        assert_eq!(text, "[\"Empty\",{\"Circle\":1},{\"Line\":[-1,2]},{\"Named\":{\"name\":\"x\",\"sides\":3}}]bigintnull\u{1f600}");
        let echo = scope.function("echo", |_, (plugin,): (Serde<Plugin>,)| Ok(plugin))?;
        assert_eq!(echo.call(scope, (value,))?.to::<Serde<Plugin>>(scope)?.0, plugin());
        Ok(())
    })
    .unwrap();
}

#[test]
fn matches_json() {
    let source = r#"{"a":[1,-2,3.5,1e300,null,true,"\ud83d\ude00",{}],"b":{"c":{"d":[[],[[]]]}},"long":"LONG","0":0}"#.replace("LONG", &"x\u{e9}".repeat(500));
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let expected: serde_json::Value = serde_json::from_str(&source).unwrap();
        scope.set("source", source.as_str())?;
        let found: Serde<serde_json::Value> = scope.eval("a", "JSON.parse(source)")?.to(scope)?;
        assert_eq!(found.0, expected);
        scope.set("back", Serde(&expected))?;
        assert!(scope.eval("a", "JSON.stringify(back) === JSON.stringify(JSON.parse(source))")?.to::<bool>(scope)?);
        Ok(())
    })
    .unwrap();
}

#[test]
fn refuses() {
    #[derive(Deserialize, Debug)]
    #[serde(deny_unknown_fields)]
    #[allow(dead_code)]
    struct Strict {
        a: u8,
        b: Option<String>,
    }
    let mut vm = Vm::new().unwrap();
    vm.enter(|scope| -> Result<()> {
        let strict = |source: &str| scope.eval("a", source).and_then(|value| value.to::<Serde<Strict>>(scope));
        assert_eq!(strict("({ a: 1 })")?.0.a, 1);
        for (source, says) in [
            ("({ a: 1, c: 2 })", "unknown field `c`"),
            ("({ b: 'x' })", "missing field `a`"),
            ("({ a: 256 })", "invalid value: integer `256`"),
            ("({ a: '1' })", "invalid type: string"),
            ("({ a: () => 1 })", "expected data, got a function"),
            ("({ get a() { throw new Error('getter') } })", "getter"),
            ("new Proxy({}, { ownKeys() { throw new Error('trap') } })", "trap"),
        ] {
            let error = strict(source).unwrap_err();
            assert!(error.message().contains(says), "{source}: {error}");
        }
        for cycle in ["const o = {}; o.o = o; o", "const l = []; l.push(l); l"] {
            let error = scope.eval("a", &format!("{{ {cycle} }}"))?.to::<Serde<serde_json::Value>>(scope).unwrap_err();
            assert!(error.message().contains("nested too deeply"), "{error}");
        }
        assert!(scope.eval("a", "'Nothing'")?.to::<Serde<Shape>>(scope).is_err());
        assert!(scope.eval("a", "({ Circle: 1, Line: 2 })")?.to::<Serde<Shape>>(scope).is_err());
        assert_eq!(scope.eval("a", "({ Empty: null })")?.to::<Serde<Shape>>(scope)?.0, Shape::Empty);
        Ok(())
    })
    .unwrap();
}
