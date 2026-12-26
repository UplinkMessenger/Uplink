//! How anything crosses between the core and a face: little-endian numbers, texts and bytes behind their length, in
//! the order of a type's fields. A type says once how it is written, how it is read and what shape it has, and
//! `bindings` writes the other side from the shape. Nothing read is trusted: a short or odd message is `None`.
use std::collections::BTreeMap;

/// A message being written. A list of numbers starts on an 8-byte boundary, so a face can look at it where it is.
#[derive(Default)]
pub struct Out(pub Vec<u8>);

impl Out {
    fn count(&mut self, n: usize) {
        self.0.extend((n as u32).to_le_bytes());
    }
    fn align(&mut self) {
        self.0.resize(self.0.len().next_multiple_of(8), 0);
    }
}

/// A message being read.
pub struct In<'a> {
    bytes: &'a [u8],
    at: usize,
}

impl<'a> In<'a> {
    pub fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, at: 0 }
    }
    fn some(&mut self, n: usize) -> Option<&'a [u8]> {
        let found = self.bytes.get(self.at..self.at.checked_add(n)?)?;
        self.at += n;
        Some(found)
    }
    fn count(&mut self) -> Option<usize> {
        Some(u32::from_le_bytes(self.some(4)?.try_into().ok()?) as usize)
    }
    fn align(&mut self) -> Option<()> {
        self.some(self.at.next_multiple_of(8) - self.at).map(drop)
    }
    /// Whether all of it was read: a message with more behind it was not written for whoever read it.
    pub fn finished(&self) -> bool {
        self.at == self.bytes.len()
    }
}

/// What a type looks like from outside.
#[derive(Clone, Debug, PartialEq)]
pub enum Shape {
    Nothing,
    Bool,
    /// A whole number by its Rust name. A browser has none of 64 bits: there one is exact up to 2^53.
    Int(&'static str),
    Float,
    Text,
    Bytes,
    /// Many of one kind of number, as they lie in memory.
    Numbers(&'static str),
    List(Box<Shape>),
    Maybe(Box<Shape>),
    /// A struct, by its name in the [`Book`].
    Record(&'static str),
    /// A set of names, by its own.
    Names(&'static str),
}

/// A struct as `wire!` has it, or a set of names as `names!` has it, whose fields have no shape.
#[derive(Clone, Debug, PartialEq)]
pub struct Record {
    pub doc: &'static str,
    /// Name, shape and doc of each.
    pub fields: Vec<(&'static str, Option<Shape>, &'static str)>,
}

/// Every named type met while describing the calls.
pub type Book = BTreeMap<&'static str, Record>;

pub trait Shaped {
    fn shape(book: &mut Book) -> Shape;
    /// The shape of many: bytes and numbers go as one block, all else one by one.
    fn shape_all(book: &mut Book) -> Shape {
        Shape::List(Box::new(Self::shape(book)))
    }
}

/// What can be written.
pub trait Put: Shaped + Sized {
    fn put(&self, out: &mut Out);
    fn put_all(all: &[Self], out: &mut Out) {
        out.count(all.len());
        for one in all {
            one.put(out);
        }
    }
}

/// What can be read. A text or bytes can be a look at the message itself, which then has to outlive it.
pub trait Take<'a>: Shaped + Sized {
    fn take(from: &mut In<'a>) -> Option<Self>;
    fn take_all(from: &mut In<'a>) -> Option<Vec<Self>> {
        let n = from.count()?;
        // Believed only as far as the message goes on, so that a wrong number asks for no memory.
        let mut all = Vec::with_capacity(n.min(from.bytes.len() - from.at));
        for _ in 0..n {
            all.push(Self::take(from)?);
        }
        Some(all)
    }
}

macro_rules! shaped {
    ($($t:ty => $shape:expr),* $(,)?) => {$(
        impl Shaped for $t {
            fn shape(_: &mut Book) -> Shape {
                $shape
            }
        }
    )*};
}
shaped!(bool => Shape::Bool, String => Shape::Text, &str => Shape::Text, &[u8] => Shape::Bytes, () => Shape::Nothing);

macro_rules! numbers {
    ($($t:ty => $shape:expr),*) => {$(
        impl Shaped for $t {
            fn shape(_: &mut Book) -> Shape {
                $shape
            }
            fn shape_all(_: &mut Book) -> Shape {
                Shape::Numbers(stringify!($t))
            }
        }
        impl Put for $t {
            fn put(&self, out: &mut Out) {
                out.0.extend(self.to_le_bytes());
            }
            fn put_all(all: &[Self], out: &mut Out) {
                out.count(all.len());
                out.align();
                out.0.extend(all.iter().flat_map(|n| n.to_le_bytes()));
            }
        }
        impl Take<'_> for $t {
            fn take(from: &mut In<'_>) -> Option<Self> {
                Some(Self::from_le_bytes(from.some(size_of::<Self>())?.try_into().ok()?))
            }
            fn take_all(from: &mut In<'_>) -> Option<Vec<Self>> {
                let n = from.count()?;
                from.align()?;
                let (all, _) = from.some(n.checked_mul(size_of::<Self>())?)?.as_chunks();
                Some(all.iter().map(|&n| Self::from_le_bytes(n)).collect())
            }
        }
    )*};
}
numbers!(i16 => Shape::Int("i16"), u16 => Shape::Int("u16"), i32 => Shape::Int("i32"), u32 => Shape::Int("u32"),
    i64 => Shape::Int("i64"), f64 => Shape::Float);

impl Shaped for u8 {
    fn shape(_: &mut Book) -> Shape {
        Shape::Int("u8")
    }
    fn shape_all(_: &mut Book) -> Shape {
        Shape::Bytes
    }
}
impl Put for u8 {
    fn put(&self, out: &mut Out) {
        out.0.push(*self);
    }
    fn put_all(all: &[Self], out: &mut Out) {
        out.count(all.len());
        out.0.extend(all);
    }
}
impl Take<'_> for u8 {
    fn take(from: &mut In<'_>) -> Option<Self> {
        from.some(1).map(|b| b[0])
    }
    fn take_all(from: &mut In<'_>) -> Option<Vec<Self>> {
        <&[u8]>::take(from).map(<[u8]>::to_vec)
    }
}
impl Put for &[u8] {
    fn put(&self, out: &mut Out) {
        u8::put_all(self, out);
    }
}
impl<'a> Take<'a> for &'a [u8] {
    fn take(from: &mut In<'a>) -> Option<Self> {
        let n = from.count()?;
        from.some(n)
    }
}

impl Put for bool {
    fn put(&self, out: &mut Out) {
        out.0.push(u8::from(*self));
    }
}
impl Take<'_> for bool {
    fn take(from: &mut In<'_>) -> Option<Self> {
        match u8::take(from)? {
            0 => Some(false),
            1 => Some(true),
            _ => None,
        }
    }
}

impl Put for &str {
    fn put(&self, out: &mut Out) {
        u8::put_all(self.as_bytes(), out);
    }
}
impl<'a> Take<'a> for &'a str {
    fn take(from: &mut In<'a>) -> Option<Self> {
        std::str::from_utf8(<&[u8]>::take(from)?).ok()
    }
}
impl Put for String {
    fn put(&self, out: &mut Out) {
        self.as_str().put(out);
    }
}
impl Take<'_> for String {
    fn take(from: &mut In<'_>) -> Option<Self> {
        <&str>::take(from).map(str::to_owned)
    }
}

impl<T: Shaped> Shaped for Vec<T> {
    fn shape(book: &mut Book) -> Shape {
        T::shape_all(book)
    }
}
impl<T: Put> Put for Vec<T> {
    fn put(&self, out: &mut Out) {
        T::put_all(self, out);
    }
}
impl<'a, T: Take<'a>> Take<'a> for Vec<T> {
    fn take(from: &mut In<'a>) -> Option<Self> {
        T::take_all(from)
    }
}

impl<T: Shaped> Shaped for Option<T> {
    fn shape(book: &mut Book) -> Shape {
        Shape::Maybe(Box::new(T::shape(book)))
    }
}
impl<T: Put> Put for Option<T> {
    fn put(&self, out: &mut Out) {
        self.is_some().put(out);
        if let Some(it) = self {
            it.put(out);
        }
    }
}
impl<'a, T: Take<'a>> Take<'a> for Option<T> {
    fn take(from: &mut In<'a>) -> Option<Self> {
        if bool::take(from)? { T::take(from).map(Some) } else { Some(None) }
    }
}

impl Put for () {
    fn put(&self, _: &mut Out) {}
}

/// Structs that cross. Written once, here: `bindings` writes the record a face uses.
#[macro_export]
macro_rules! wire {
    ($( $(#[doc = $doc:literal])* pub struct $name:ident $(<$life:lifetime>)? { $( $(#[doc = $about:literal])* pub $field:ident: $t:ty ),* $(,)? } )*) => {$(
        $(#[doc = $doc])*
        #[derive(Clone, Debug, PartialEq)]
        pub struct $name $(<$life>)? { $( $(#[doc = $about])* pub $field: $t ),* }

        impl $(<$life>)? $crate::wire::Shaped for $name $(<$life>)? {
            fn shape(book: &mut $crate::wire::Book) -> $crate::wire::Shape {
                let fields = vec![$( (stringify!($field), Some(<$t as $crate::wire::Shaped>::shape(book)), concat!($($about, "\n"),*)) ),*];
                book.insert(stringify!($name), $crate::wire::Record { doc: concat!($($doc, "\n"),*), fields });
                $crate::wire::Shape::Record(stringify!($name))
            }
        }
        impl $(<$life>)? $crate::wire::Put for $name $(<$life>)? {
            fn put(&self, out: &mut $crate::wire::Out) {
                $( self.$field.put(out); )*
            }
        }
        impl<'a> $crate::wire::Take<'a> for $name $(<$life>)? {
            fn take(from: &mut $crate::wire::In<'a>) -> Option<Self> {
                Some(Self { $( $field: $crate::wire::Take::take(from)? ),* })
            }
        }
    )*};
}

/// Sets of names that cross, each as one byte. Apart from [`wire!`] because a face has them as an enum.
#[macro_export]
macro_rules! names {
    ($( $(#[doc = $doc:literal])* pub enum $name:ident { $( $(#[doc = $about:literal])* $one:ident ),* $(,)? } )*) => {$(
        $(#[doc = $doc])*
        #[derive(Clone, Copy, Debug, PartialEq, Eq)]
        pub enum $name { $( $(#[doc = $about])* $one ),* }

        #[allow(dead_code)]
        impl $name {
            /// Each of them, in order.
            pub const ALL: &[Self] = &[$( Self::$one ),*];

            /// The one a face has under this name.
            pub fn named(name: &str) -> Option<Self> {
                let at = [$( stringify!($one) ),*].iter().position(|one| one.eq_ignore_ascii_case(name))?;
                Some(Self::ALL[at])
            }
        }

        impl $crate::wire::Shaped for $name {
            fn shape(book: &mut $crate::wire::Book) -> $crate::wire::Shape {
                let fields = vec![$( (stringify!($one), None, concat!($($about, "\n"),*)) ),*];
                book.insert(stringify!($name), $crate::wire::Record { doc: concat!($($doc, "\n"),*), fields });
                $crate::wire::Shape::Names(stringify!($name))
            }
        }
        impl $crate::wire::Put for $name {
            fn put(&self, out: &mut $crate::wire::Out) {
                (*self as u8).put(out);
            }
        }
        impl $crate::wire::Take<'_> for $name {
            fn take(from: &mut $crate::wire::In<'_>) -> Option<Self> {
                Self::ALL.get(u8::take(from)? as usize).copied()
            }
        }
    )*};
}

#[cfg(test)]
mod tests {
    use super::*;

    wire! {
        /// One of everything.
        pub struct Everything<'a> {
            /// A flag.
            pub yes: bool,
            pub small: u8,
            pub signed: i32,
            pub large: i64,
            pub real: f64,
            pub text: String,
            pub lent: &'a str,
            pub bytes: Vec<u8>,
            pub times: Vec<i64>,
            pub names: Vec<String>,
            pub maybe: Option<String>,
            pub side: Side,
        }
    }
    names! {
        pub enum Side { Left, Right }
    }

    fn sample() -> Everything<'static> {
        Everything {
            yes: true,
            small: 7,
            signed: -9,
            large: -(1 << 52),
            real: 0.25,
            text: "café 👋".into(),
            lent: "lent",
            bytes: vec![1, 2, 3],
            times: vec![i64::MIN, 0, i64::MAX],
            names: vec!["a".into(), String::new()],
            maybe: Some("x".into()),
            side: Side::Right,
        }
    }

    #[test]
    fn what_is_written_is_read_back() {
        let mut out = Out::default();
        sample().put(&mut out);
        let mut from = In::new(&out.0);
        assert_eq!(Everything::take(&mut from), Some(sample()));
        assert!(from.finished());
    }

    #[test]
    fn a_message_cut_short_anywhere_is_refused() {
        let mut out = Out::default();
        sample().put(&mut out);
        for n in 0..out.0.len() {
            assert_eq!(Everything::take(&mut In::new(&out.0[..n])), None, "cut at {n}");
        }
    }

    #[test]
    fn a_length_that_lies_costs_no_memory() {
        let mut long = u32::MAX.to_le_bytes().to_vec();
        long.extend([0; 12]);
        assert_eq!(<Vec<String>>::take(&mut In::new(&long)), None);
        assert_eq!(<Vec<i64>>::take(&mut In::new(&long)), None);
        assert_eq!(<Vec<u8>>::take(&mut In::new(&long)), None);
    }

    #[test]
    fn numbers_start_on_an_eight_byte_boundary() {
        let mut out = Out::default();
        true.put(&mut out);
        vec![1i64, 2].put(&mut out);
        assert_eq!(out.0.len(), 8 + 16);
        assert_eq!(out.0[8..16], 1i64.to_le_bytes());
    }
}
