//! A week of messages cut to fit a summary's budget (lib/tldr/tldr_week.dart). Where it cuts and what it writes are
//! what the summaries already made are found by, so neither may change.
use super::is_gap;
use crate::{calls, wire};

wire! {
    /// A message to put in a summary's words, and how many bytes there are for it after the name it is said under.
    pub struct RecapLine<'a> {
        pub text: &'a str,
        pub room: u32,
    }
    /// A piece of one message: as many of its letters (UTF-16's, as Dart counts them), and how they read there, with
    /// one space for every gap and none at its ends.
    pub struct RecapPiece {
        pub letters: u32,
        pub text: String,
    }
}

calls! {
    now {
        /// Cuts each message into as few pieces as fit its room. One that fits, or says nothing, is one piece.
        pub fn recap_pieces(lines: Vec<RecapLine>) -> Vec<Vec<RecapPiece>> {
            lines.iter().map(|line| pieces(line.text, line.room as usize)).collect()
        }
    }
}

fn pieces(mut text: &str, room: usize) -> Vec<RecapPiece> {
    let mut found = Vec::new();
    loop {
        let (one, rest) = text.split_at(cut(text, room));
        found.push(RecapPiece { letters: one.encode_utf16().count() as u32, text: tidy(one) });
        if rest.is_empty() {
            return found;
        }
        text = rest;
    }
}

/// How much of `text` fits, whole letters only. One letter at least, or there would be no end to it.
fn cut(text: &str, room: usize) -> usize {
    if text.len() <= room {
        return text.len();
    }
    text.floor_char_boundary(room).max(text.chars().next().map_or(0, char::len_utf8))
}

/// What a prompt's line does to its text (SummaryKind.line): `\s+` is one space, then trimmed, which in Dart takes the
/// next-line letter for a space too.
fn tidy(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut gaps = false;
    for c in text.chars() {
        if is_gap(c) {
            gaps = true;
            continue;
        }
        if gaps {
            out.push(' ');
            gaps = false;
        }
        out.push(c);
    }
    out.trim_matches([' ', '\u{85}']).into()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(text: &str, room: usize) -> Vec<(u32, String)> {
        pieces(text, room).into_iter().map(|piece| (piece.letters, piece.text)).collect()
    }

    #[test]
    fn cut_by_bytes_as_written_and_measured_in_utf16() {
        let text = "x".repeat(1021) + " 🎶 \na ";
        assert_eq!(read(&text, 1024), [(1022, "x".repeat(1021)), (6, "🎶 a".into())]);
        assert_eq!(read("", 1300), [(0, String::new())]);
        assert_eq!(read("🎶🎶", 5), [(2, "🎶".into()), (2, "🎶".into())]);
        assert_eq!(read("字", 1), [(1, "字".into())]);
    }

    #[test]
    fn every_gap_is_one_space_and_none_is_at_the_ends() {
        assert_eq!(tidy("\u{feff}\t a \u{2028}\u{3000}b\u{a0}"), "a b");
        // The next-line letter is not a gap, and yet is trimmed.
        assert_eq!(tidy(" \u{85} a\u{85}b \u{85}"), "a\u{85}b");
        // Not a space to either.
        assert_eq!(tidy("\u{200b}a"), "\u{200b}a");
    }
}
