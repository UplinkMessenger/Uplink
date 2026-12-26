//! Everything a face can ask of the core. A call is a Rust function written once, with its doc, inside `calls!` in
//! the part it belongs to; `bindings` writes the function a face calls. A call's number is its place in [`all`], and
//! both sides carry the same [`contract`], so no face can ask a core of another build for the wrong thing.
use crate::wire::{Book, In, Out, Put, Shape};
use std::cell::Cell;
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{LazyLock, Once};

/// One call: how to run it on a request, and what it looks like from outside.
pub struct Call {
    pub name: &'static str,
    pub doc: &'static str,
    /// Answered on one of the core's own threads, and so may take its time, touch files and keep things. The rest are
    /// answered at once on the thread that asked, a screen's as likely as not: short work on what is given, nothing
    /// kept, so that a browser can hold a second copy of the core for them.
    pub aside: bool,
    /// Runs it on a request it can read, and says how it went.
    pub run: fn(&mut In<'_>, &mut Out) -> Outcome,
    pub shape: fn(&mut Book) -> Said,
}

/// The name and shape of each thing given, and the shape of the answer.
pub type Said = (Vec<(&'static str, Shape)>, Shape);

/// How a request went: the first four bytes of every answer.
#[derive(Clone, Copy, PartialEq, Debug)]
#[repr(u32)]
pub enum Outcome {
    /// The answer follows.
    Done,
    /// The world outside refused (a file, a disk): why follows, in words with nothing private in them.
    Refused,
    /// No call has that number, or the request can't be read: a face of another build.
    Unread,
    /// The core failed over it: where in its source follows, and never what was asked.
    Failed,
}

/// Why something outside the core could not be done, in words that name no file and nobody.
#[derive(Debug, PartialEq)]
pub struct Refusal(pub String);

impl From<std::io::Error> for Refusal {
    fn from(error: std::io::Error) -> Self {
        // An error of the system's says what, never which file. One made in this crate says only what it is given.
        Self(error.to_string())
    }
}

/// What a call gives back: something of the wire, or that or a [`Refusal`].
pub trait Answer {
    type Of: Put;
    fn write(self, out: &mut Out) -> Outcome;
}

impl<T: Put> Answer for T {
    type Of = T;
    fn write(self, out: &mut Out) -> Outcome {
        self.put(out);
        Outcome::Done
    }
}

impl<T: Put> Answer for Result<T, Refusal> {
    type Of = T;
    fn write(self, out: &mut Out) -> Outcome {
        match self {
            Ok(it) => it.write(out),
            Err(why) => {
                why.0.put(out);
                Outcome::Refused
            }
        }
    }
}

/// The calls of one part of the core: those in `now` answered at once, those in `aside` on a thread of the core's.
#[macro_export]
macro_rules! calls {
    ($(now { $($now:tt)* })? $(aside { $($aside:tt)* })?) => {
        $($($now)*)?
        $($($aside)*)?
        pub static CALLS: &[&[$crate::calls::Call]] = &[$($crate::calls!(@list false $($now)*),)? $($crate::calls!(@list true $($aside)*),)?];
    };
    (@list $aside:literal $( $(#[doc = $doc:literal])* pub fn $name:ident($($arg:ident: $t:ty),* $(,)?) $(-> $r:ty)? $body:block )*) => {
        &[$( $crate::calls::Call {
            name: stringify!($name),
            doc: concat!($($doc, "\n"),*),
            aside: $aside,
            run: |from, out| {
                $( let Some($arg) = <$t as $crate::wire::Take>::take(from) else { return $crate::calls::Outcome::Unread }; )*
                if !from.finished() {
                    return $crate::calls::Outcome::Unread;
                }
                $crate::calls::Answer::write($name($($arg),*), out)
            },
            shape: |book| (
                vec![$( (stringify!($arg), <$t as $crate::wire::Shaped>::shape(book)) ),*],
                $crate::calls!(@shape book $($r)?),
            ),
        } ),*]
    };
    (@shape $book:ident) => { <() as $crate::wire::Shaped>::shape($book) };
    (@shape $book:ident $r:ty) => { <<$r as $crate::calls::Answer>::Of as $crate::wire::Shaped>::shape($book) };
}

/// Every call there is, in the order of the parts in lib.rs.
pub fn all() -> impl Iterator<Item = &'static Call> {
    crate::PARTS.iter().flat_map(|part| part.iter()).flat_map(|some| some.iter())
}

/// The bytes an answer begins with: its outcome, then the ticket of one that was put aside (door.rs).
pub const HEAD: usize = 8;

thread_local! {
    /// Where the last failure on this thread was, in the core's source.
    static FAILED_AT: Cell<Option<String>> = const { Cell::new(None) };
}

/// Runs one request and writes its answer.
pub fn answer(number: u32, request: &[u8]) -> Vec<u8> {
    static QUIET: Once = Once::new();
    // The usual message of a failure can quote what was being worked on, and goes to a log. Only the place is kept.
    QUIET.call_once(|| {
        let usual = std::panic::take_hook();
        std::panic::set_hook(Box::new(move |info| {
            FAILED_AT.set(info.location().map(|at| format!("{}:{}", at.file(), at.line())));
            if cfg!(test) {
                usual(info);
            }
        }))
    });
    let mut out = Out(vec![0; HEAD]);
    // A failure in one call is that call's and not the app's end. What a part keeps between calls it holds behind a
    // lock, and a lock whose holder failed fails the next call too, rather than go on from half a change.
    let went = catch_unwind(AssertUnwindSafe(|| match all().nth(number as usize) {
        Some(call) => (call.run)(&mut In::new(request), &mut out),
        None => Outcome::Unread,
    }));
    let went = went.unwrap_or_else(|_| {
        out.0.truncate(HEAD);
        FAILED_AT.take().unwrap_or_default().put(&mut out);
        Outcome::Failed
    });
    out.0[..4].copy_from_slice(&(went as u32).to_le_bytes());
    out.0
}

/// A number for the whole table: every name, every thing given and every type.
pub fn contract() -> u32 {
    static SAID: LazyLock<u32> = LazyLock::new(|| {
        let mut book = Book::new();
        let mut said = String::new();
        for call in all() {
            said += &format!("{} {} {:?}\n", call.name, call.aside, (call.shape)(&mut book));
        }
        for (name, record) in &book {
            let fields: Vec<_> = record.fields.iter().map(|(name, shape, _)| (name, shape)).collect();
            said += &format!("{name} {fields:?}\n");
        }
        // FNV-1a: it has to tell two builds apart, not to stop anyone.
        said.bytes().fold(0x811c_9dc5, |hash, byte| (hash ^ u32::from(byte)).wrapping_mul(0x0100_0193))
    });
    *SAID
}

#[cfg(test)]
mod tests {
    use super::*;

    calls! {
        now {
            /// Adds.
            pub fn sum(numbers: Vec<i64>, more: i64) -> i64 {
                numbers.iter().sum::<i64>() + more
            }
            pub fn nothing() {}
        }
        aside {
            pub fn shout(text: &str) -> Option<String> {
                (!text.is_empty()).then(|| text.to_uppercase())
            }
            pub fn read_it(path: &str) -> Result<Vec<u8>, Refusal> {
                Ok(std::fs::read(path)?)
            }
        }
    }

    fn run(call: &Call, request: &[u8]) -> (Outcome, Vec<u8>) {
        let mut out = Out::default();
        ((call.run)(&mut In::new(request), &mut out), out.0)
    }

    #[test]
    fn a_call_is_run_from_its_bytes() {
        let [now, aside] = CALLS else { panic!() };
        let mut request = Out::default();
        vec![1i64, 2, 3].put(&mut request);
        4i64.put(&mut request);
        assert_eq!(run(&now[0], &request.0), (Outcome::Done, 10i64.to_le_bytes().to_vec()));
        // One byte too many, or too few, and it is not run at all.
        request.0.push(0);
        assert_eq!(run(&now[0], &request.0).0, Outcome::Unread);
        request.0.truncate(9);
        assert_eq!(run(&now[0], &request.0).0, Outcome::Unread);
        assert_eq!((now[0].doc, now[1].doc, now[0].aside, aside[0].aside), (" Adds.\n", "", false, true));
        nothing();
        assert_eq!(shout(""), None);
    }

    #[test]
    fn a_file_that_is_not_there_is_refused_and_not_named() {
        let mut request = Out::default();
        "/nowhere/secret-name".put(&mut request);
        let (went, said) = run(&CALLS[1][1], &request.0);
        assert_eq!(went, Outcome::Refused);
        assert!(!String::from_utf8_lossy(&said).contains("secret-name"));
    }

    #[test]
    fn a_number_nobody_has_and_a_request_nobody_can_read() {
        let unread = (Outcome::Unread as u32).to_le_bytes();
        assert_eq!(answer(u32::MAX, &[])[..4], unread);
        let first = all().position(|call| !(call.shape)(&mut Book::new()).0.is_empty()).unwrap();
        assert_eq!(answer(first as u32, &[])[..4], unread);
    }

    #[test]
    fn no_two_calls_share_a_name() {
        let mut names: Vec<_> = all().map(|call| call.name).collect();
        let n = names.len();
        names.sort_unstable();
        names.dedup();
        assert_eq!(names.len(), n);
    }
}
