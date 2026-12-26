//! Writes the Dart side of every call (dart/lib/src/core.g.dart) from the same table that answers them. `cargo test`
//! fails where the file there is another than this would write; `make core` writes it.
use crate::calls::{Call, all, contract};
use crate::wire::{Book, Record, Shape};
use std::collections::BTreeSet;
use std::fmt::Write;

/// Where the written file belongs, from this crate.
pub const DART: &str = "dart/lib/src/core.g.dart";

pub fn dart() -> String {
    let mut book = Book::new();
    let calls: Vec<_> = all().map(|call| (call, (call.shape)(&mut book))).collect();
    let (mut given, mut answered) = (BTreeSet::new(), BTreeSet::new());
    for (_, (args, answer)) in &calls {
        for (_, shape) in args {
            reach(shape, &book, &mut given);
        }
        reach(answer, &book, &mut answered);
    }
    let mut to = format!(
        "// Written by `make core` from native/core. Change it there.\n// ignore_for_file: type=lint\npart of '../uplink_core.dart';\n\nconst _contract = {:#010x};\n",
        contract()
    );
    for (name, record) in &book {
        named(&mut to, name, record, given.contains(name), answered.contains(name));
    }
    for (number, (call, (args, answer))) in calls.iter().enumerate() {
        function(&mut to, number, call, args, answer);
    }
    to
}

/// Every named type a shape holds, itself or further down.
fn reach(shape: &Shape, book: &Book, found: &mut BTreeSet<&'static str>) {
    match shape {
        Shape::List(of) | Shape::Maybe(of) => reach(of, book, found),
        Shape::Record(name) | Shape::Names(name) if found.insert(name) => {
            for shape in book[name].fields.iter().filter_map(|(_, shape, _)| shape.as_ref()) {
                reach(shape, book, found);
            }
        }
        _ => {}
    }
}

fn doc(to: &mut String, doc: &str) {
    for line in doc.lines() {
        writeln!(to, "///{line}").unwrap();
    }
}

fn camel(name: &str) -> String {
    let mut words = name.split('_');
    let first = words.next().unwrap_or_default();
    let rest = words.map(|word| word[..1].to_uppercase() + &word[1..]);
    first[..1].to_lowercase() + &first[1..] + &rest.collect::<String>()
}

fn named(to: &mut String, name: &str, record: &Record, given: bool, answered: bool) {
    to.push('\n');
    doc(to, record.doc);
    let names: Vec<_> = record.fields.iter().map(|(name, ..)| camel(name)).collect();
    if record.fields.iter().any(|(_, shape, _)| shape.is_none()) {
        writeln!(to, "enum {name} {{ {} }}", names.join(", ")).unwrap();
        return;
    }
    writeln!(to, "typedef {name} = ({{").unwrap();
    let fields: Vec<_> = names.iter().zip(record.fields.iter().map(|(_, shape, about)| (shape.as_ref().unwrap(), about))).collect();
    for (field, (shape, about)) in &fields {
        for line in about.lines() {
            writeln!(to, "  ///{line}").unwrap();
        }
        writeln!(to, "  {} {field},", kind(shape)).unwrap();
    }
    to.push_str("});\n");
    if answered {
        let read: Vec<_> = fields.iter().map(|(field, (shape, _))| format!("{field}: {}", read(shape))).collect();
        writeln!(to, "{name} _read{name}(In i) => ({});", read.join(", ")).unwrap();
    }
    if given {
        writeln!(to, "void _put{name}(Out o, {name} v) {{").unwrap();
        for (field, (shape, _)) in &fields {
            writeln!(to, "  {};", put(shape, &format!("v.{field}"))).unwrap();
        }
        to.push_str("}\n");
    }
}

fn function(to: &mut String, number: usize, call: &Call, args: &[(&str, Shape)], answer: &Shape) {
    to.push('\n');
    doc(to, call.doc);
    let taken: Vec<_> = args.iter().map(|(name, shape)| (camel(name), shape)).collect();
    // Two things in order are plain enough; more are named where they are called.
    let list = if taken.len() > 2 {
        let each =
            taken.iter().map(|(name, shape)| format!("{}{} {name}", if matches!(shape, Shape::Maybe(_)) { "" } else { "required " }, kind(shape)));
        format!("({{{}}})", each.collect::<Vec<_>>().join(", "))
    } else {
        format!("({})", taken.iter().map(|(name, shape)| format!("{} {name}", kind(shape))).collect::<Vec<_>>().join(", "))
    };
    let (gives, way) = if call.aside { (format!("Future<{}>", kind(answer)), "_door.ask") } else { (kind(answer), "_door.call") };
    let puts: Vec<_> = taken.iter().map(|(name, shape)| put(shape, name)).collect();
    let writes = match puts.as_slice() {
        [] => "(o) {}".into(),
        [one] => format!("(o) => {one}"),
        many => format!("(o) {{\n      {};\n    }}", many.join(";\n      ")),
    };
    let reads = if *answer == Shape::Nothing { "(i) {}".into() } else { format!("(i) => {}", read(answer)) };
    writeln!(to, "{gives} {}{list} => {way}({number}, {writes}, {reads});", camel(call.name)).unwrap();
}

/// A shape as Dart names it.
fn kind(shape: &Shape) -> String {
    match shape {
        Shape::Nothing => "void".into(),
        Shape::Bool => "bool".into(),
        Shape::Int(_) => "int".into(),
        Shape::Float => "double".into(),
        Shape::Text => "String".into(),
        Shape::Bytes => "Uint8List".into(),
        Shape::Numbers("f64") => "List<double>".into(),
        Shape::Numbers(_) => "List<int>".into(),
        Shape::List(of) => format!("List<{}>", kind(of)),
        Shape::Maybe(of) => format!("{}?", kind(of)),
        Shape::Record(name) | Shape::Names(name) => (*name).into(),
    }
}

/// The Dart that reads one from `i`.
fn read(shape: &Shape) -> String {
    match shape {
        Shape::Nothing => "null".into(),
        Shape::Bool => "i.flag()".into(),
        Shape::Int(size) => format!("i.{size}()"),
        Shape::Float => "i.f64()".into(),
        Shape::Text => "i.text()".into(),
        Shape::Bytes => "i.bytes()".into(),
        Shape::Numbers(size) => format!("i.{size}s()"),
        Shape::List(of) => format!("i.list(() => {})", read(of)),
        Shape::Maybe(of) => format!("i.maybe(() => {})", read(of)),
        Shape::Names(name) => format!("{name}.values[i.u8()]"),
        Shape::Record(name) => format!("_read{name}(i)"),
    }
}

/// The Dart that writes `what` to `o`.
fn put(shape: &Shape, what: &str) -> String {
    match shape {
        Shape::Nothing => "null".into(),
        Shape::Bool => format!("o.flag({what})"),
        Shape::Int(size) => format!("o.{size}({what})"),
        Shape::Float => format!("o.f64({what})"),
        Shape::Text => format!("o.text({what})"),
        Shape::Bytes => format!("o.bytes({what})"),
        Shape::Numbers(size) => format!("o.{size}s({what})"),
        Shape::List(of) => format!("o.list({what}, (v) => {})", put(of, "v")),
        Shape::Maybe(of) => format!("o.maybe({what}, (v) => {})", put(of, "v")),
        Shape::Names(_) => format!("o.u8({what}.index)"),
        Shape::Record(name) => format!("_put{name}(o, {what})"),
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_dart_side_is_the_one_written_from_this() {
        let there = std::fs::read_to_string(super::DART).unwrap_or_default();
        assert!(there == super::dart(), "dart/lib/src/core.g.dart is out of date: run `make core`");
    }
}
