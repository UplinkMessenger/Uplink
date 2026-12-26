//! What people wrote: how it is compared, the pieces a week's summary is asked for in, and the sections of a chat's map.
mod recap;
mod topics;

pub use recap::CALLS as RECAP;
pub use topics::CALLS as TOPICS;

/// A text for comparing: small letters, and straight quotes for curly ones. One letter for each, as Dart has it.
pub(crate) fn fold(text: &str) -> impl Iterator<Item = char> + '_ {
    text.chars().map(|c| match c {
        '‘' | '’' => '\'',
        '“' | '”' => '"',
        _ => c.to_lowercase().next().unwrap_or(c),
    })
}

/// What JavaScript's and Dart's `\s` match.
pub(crate) fn is_gap(c: char) -> bool {
    (c.is_whitespace() && c != '\u{85}') || c == '\u{feff}'
}
