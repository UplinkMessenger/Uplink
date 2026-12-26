//! What it takes for a row to be found, and in what order rows are given.
use crate::{calls, names, wire};
use memchr::memmem::Finder;
use std::cmp::{Ordering, Reverse};

names! {
    /// Which rows are found, and in what order.
    pub enum Matching {
        /// Where the text is what was typed, begins with it, has it, or every word is in what is said about it: in this
        /// order, and in one of these by group, newest and title.
        Ranked,
        /// The same rows in the order they were given.
        Every,
        /// Where what was typed is in either, as it is. Every row of a group other than 0.
        Phrase,
        /// Where every word is in either. With more than the limit, those whose text begins with the first come first.
        Words,
        /// Every word, by where the worst of them is: how a menu of commands is filtered.
        Menu,
        /// Where what was typed is in the text, or is all there is about it. In the order of `Ranked`.
        Choices,
        /// Where either is just what was typed.
        Exact,
        /// As `Phrase` in every group, or where three digits or more, given as the word, are in the title.
        Chats,
    }
}

wire! {
    pub struct SearchRow<'a> {
        /// Rows of a lower one come first.
        pub group: i32,
        pub at: i64,
        /// What decides between two alike.
        pub title: &'a str,
        pub text: &'a str,
        pub about: &'a str,
    }
    pub struct SearchFound {
        /// How many there are, with those left out.
        pub total: u32,
        /// The places of those found, among the rows asked about.
        pub places: Vec<u32>,
        /// Those a menu has only for what is said about them.
        pub about: Vec<u32>,
    }
}

calls! {
    now {
        /// Finds `query` in rows whose texts are folded as it is, `words` being its words. No more than `limit`; 0 for
        /// all.
        pub fn search_rows(rows: Vec<SearchRow>, matching: Matching, query: &str, words: Vec<&str>, limit: u32) -> SearchFound {
            let asked = Asked::new(query, words);
            let hits = rows.iter().enumerate().filter_map(|(place, row)| asked.hit(matching, place, row));
            best(hits.collect(), matching, limit as usize)
        }
    }
}

/// What was typed, ready to be looked for.
pub(super) struct Asked<'a> {
    query: Finder<'a>,
    words: Vec<Finder<'a>>,
}

impl<'a> Asked<'a> {
    pub fn new(query: &'a str, words: impl IntoIterator<Item = &'a str>) -> Self {
        Self { query: Finder::new(query), words: words.into_iter().map(Finder::new).collect() }
    }

    pub fn hit<'r>(&self, matching: Matching, place: usize, row: &SearchRow<'r>) -> Option<Hit<'r>> {
        let (score, about) = self.score(matching, row)?;
        Some(Hit { place: place as u32, score, about, group: row.group, at: row.at, title: row.title })
    }

    /// How well a row answers, and whether only what is said about it does.
    fn score(&self, matching: Matching, row: &SearchRow) -> Option<(u8, bool)> {
        let (text, about) = (row.text.as_bytes(), row.about.as_bytes());
        let query = self.query.needle();
        let has = |all: &[u8], some: &Finder| some.find(all).is_some();
        let either = |some: &Finder| has(text, some) || has(about, some);
        let score = match matching {
            Matching::Ranked | Matching::Every if query.is_empty() => 0,
            Matching::Ranked | Matching::Every if text == query => 4,
            Matching::Ranked | Matching::Every if text.starts_with(query) => 3,
            Matching::Ranked | Matching::Every if has(text, &self.query) => 2,
            Matching::Ranked | Matching::Every if self.words.iter().all(|word| has(about, word)) => 1,
            Matching::Phrase if row.group != 0 || either(&self.query) => 0,
            Matching::Words if self.words.iter().all(either) => self.words.first().is_some_and(|word| text.starts_with(word.needle())).into(),
            Matching::Menu => {
                let mut places = self.words.iter().map(|word| place_of(word.needle(), text, about));
                let worst = places.clone().try_fold(0, |worst, place| Some(worst.max(place?)))?;
                return Some((worst, !self.words.is_empty() && places.all(|place| place == Some(3))));
            }
            Matching::Choices if about == query || has(text, &self.query) => 0,
            Matching::Exact if about == query || text == query => 0,
            Matching::Chats if either(&self.query) => 0,
            Matching::Chats if self.words.first().is_some_and(|digits| digits.needle().len() >= 3 && has(row.title.as_bytes(), digits)) => 0,
            _ => return None,
        };
        Some((score, false))
    }
}

/// Where a menu finds a word: 0 at the start of the text, 1 where a word of it begins or ends, 2 within one, 3 in what
/// is said about it.
fn place_of(word: &[u8], text: &[u8], about: &[u8]) -> Option<u8> {
    // The letters of a word are ASCII's, as in the menu this follows.
    let letter = |byte: u8| byte.is_ascii_alphanumeric() || byte == b'_';
    let found = |all: &[u8]| Finder::new(word).find(all).is_some();
    if text.starts_with(word) {
        return Some(0);
    }
    let edge = text.windows(word.len() + 1).any(|some| some[1..] == *word && letter(some[0]) != letter(word[0]));
    if edge {
        Some(1)
    } else if found(text) {
        Some(2)
    } else {
        found(about).then_some(3)
    }
}

/// A row that was found, and all that its place in the list goes by.
pub(super) struct Hit<'a> {
    place: u32,
    score: u8,
    about: bool,
    group: i32,
    at: i64,
    title: &'a str,
}

impl Hit<'_> {
    fn before(&self, other: &Self, matching: Matching) -> Ordering {
        let order = match matching {
            Matching::Menu => (self.group, self.score).cmp(&(other.group, other.score)),
            Matching::Words => other.score.cmp(&self.score),
            _ => (Reverse(self.score), self.group, Reverse(self.at))
                .cmp(&(Reverse(other.score), other.group, Reverse(other.at)))
                // By UTF-16, as Dart sorts.
                .then_with(|| self.title.encode_utf16().cmp(other.title.encode_utf16())),
        };
        order.then(self.place.cmp(&other.place))
    }
}

/// The first `limit` of the hits, which come in the order of their rows.
pub(super) fn best(mut hits: Vec<Hit>, matching: Matching, limit: usize) -> SearchFound {
    let total = hits.len() as u32;
    let many = limit > 0 && hits.len() > limit;
    let sorted = match matching {
        Matching::Ranked | Matching::Choices | Matching::Menu => true,
        Matching::Words => many,
        _ => false,
    };
    let order = |a: &Hit, b: &Hit| a.before(b, matching);
    if sorted && many {
        hits.select_nth_unstable_by(limit, order);
    }
    if many {
        hits.truncate(limit);
    }
    if sorted {
        hits.sort_unstable_by(order);
    }
    SearchFound {
        total,
        places: hits.iter().map(|hit| hit.place).collect(),
        about: hits.iter().filter(|hit| hit.about).map(|hit| hit.place).collect(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ROW: SearchRow = SearchRow { group: 0, at: 0, title: "", text: "", about: "" };

    fn find(rows: Vec<SearchRow>, matching: Matching, query: &str, limit: u32) -> (u32, Vec<u32>) {
        let words = query.split(' ').filter(|word| !word.is_empty()).collect();
        let found = search_rows(rows, matching, query, words, limit);
        (found.total, found.places)
    }

    #[test]
    fn ranked_by_how_well_then_group_newest_title_and_place() {
        let row = |group, at, title| SearchRow { group, at, title, text: "a", ..ROW };
        // U+E000 comes after a rocket in UTF-16, and before it in the letters' own order.
        let rows = vec![row(2, 50, "A"), row(1, -1, "A"), row(1, 50, "\u{e000}"), row(1, 50, "🚀"), row(1, 50, "A"), row(1, 50, "A")];
        assert_eq!(find(rows, Matching::Ranked, "a", 4), (6, vec![4, 5, 3, 2]));
        let text = |text, about| SearchRow { text, about, ..ROW };
        let rows = vec![text("x a", ""), text("x", "a b"), text("a b", ""), text("b", "b"), text("a", ""), text("ab", "")];
        assert_eq!(find(rows, Matching::Ranked, "a", 0), (5, vec![4, 2, 5, 0, 1]));
        let rows = vec![text("said", "b in a"), text("b", "a"), text("a b", "")];
        assert_eq!(find(rows, Matching::Every, "a b", 0), (2, vec![0, 2]));
    }

    #[test]
    fn each_way_of_matching_finds_its_own() {
        let rows = || {
            vec![
                SearchRow { text: "ada", about: "17", title: "5551234", ..ROW },
                SearchRow { text: "bo", about: "ada", at: 5, title: "12", ..ROW },
                SearchRow { text: "the ada", about: "x", group: 1, ..ROW },
                SearchRow { text: "cy", group: 1, ..ROW },
            ]
        };
        assert_eq!(find(rows(), Matching::Phrase, "ada", 0), (4, vec![0, 1, 2, 3]));
        assert_eq!(find(rows(), Matching::Phrase, "ada", 3), (4, vec![0, 1, 2]));
        assert_eq!(find(rows(), Matching::Words, "a d", 0), (3, vec![0, 1, 2]));
        assert_eq!(find(rows(), Matching::Words, "bo ada", 0), (1, vec![1]));
        assert_eq!(find(rows(), Matching::Words, "ada", 1), (3, vec![0]));
        assert_eq!(find(rows(), Matching::Choices, "ada", 0), (3, vec![1, 0, 2]));
        assert_eq!(find(rows(), Matching::Exact, "ada", 0), (2, vec![0, 1]));
        assert_eq!(find(rows(), Matching::Chats, "17", 0), (1, vec![0]));
        assert_eq!(find(rows(), Matching::Chats, "555", 0), (1, vec![0]));
        assert_eq!(find(rows(), Matching::Chats, "12", 0), (0, vec![]));
    }

    #[test]
    fn a_menu_goes_by_where_the_worst_word_is() {
        let row = |text, about| SearchRow { text, about, ..ROW };
        let rows = vec![
            row("unmute", "sound"),
            row("a sound", ""),
            row("resound", ""),
            row("soundboard", ""),
            row("sound_a", "x"),
            row("été sound", ""),
            row("none", ""),
        ];
        let found = search_rows(rows, Matching::Menu, "sound", vec!["sound"], 0);
        assert_eq!((found.total, found.places, found.about), (6, vec![3, 4, 1, 5, 2, 0], vec![0]));
        // Within a word first, then where another ends.
        let found = search_rows(vec![row("aba ba", "")], Matching::Menu, "ba", vec!["ba"], 0);
        assert_eq!(found.places, [0]);
        assert_eq!(place_of(b"ba", b"aba ba", b""), Some(1));
        assert_eq!(search_rows(vec![row("a", ""), row("b", "")], Matching::Menu, "", vec![], 0).places, [0, 1]);
    }
}
