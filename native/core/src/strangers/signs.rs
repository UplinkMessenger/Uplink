//! Looks for every sign at once: some 300 patterns, tried together wherever a word of the text may begin. Tried from
//! everywhere at once instead, what is met on the way depends on the whole text so far and never repeats, and a text
//! takes 500 times as long.
use super::kinds::{self, TextKind};
use super::scams::{self, ScamSign};
use super::spam::{self, SpamSign};
use crate::text::{fold, is_gap};
use regex_automata::hybrid::dfa::{Cache, DFA};
use regex_automata::{Anchored, Input, MatchKind, PatternSet, util::syntax};
use std::sync::{LazyLock, Mutex};

/// What a pattern is a sign of.
#[derive(Clone, Copy, PartialEq)]
pub enum Of {
    /// That a company wrote it.
    Business,
    Sure(TextKind),
    Lesser(TextKind),
    Spam(SpamSign),
    Scam(ScamSign),
}

/// Patterns, by what they are signs of. They are read against [`letter`]s, not the text itself, and only from where a
/// letter or digit isn't: each begins with what is before its first word, or with `^`.
pub type Signs = &'static [(Of, &'static [&'static str])];

/// Those that are words of their own, never part of a longer one: "locked" isn't in "unlocked".
const WORDS: &[Signs] = &[kinds::SIGNS, spam::SIGNS, scams::SIGNS];
/// Those that say themselves where they begin and end.
const ANYWHERE: &[Signs] = &[spam::ANYWHERE];

struct Rules {
    of: Vec<Of>,
    all: DFA,
    /// What has been worked out so far, 2 MB at most. One for all threads: a text takes a millionth of a second.
    known: Mutex<Cache>,
}

static RULES: LazyLock<Rules> = LazyLock::new(|| {
    let mut of = Vec::new();
    let mut patterns = Vec::new();
    for (signs, word) in [(WORDS, true), (ANYWHERE, false)] {
        for (sign, pattern) in signs.iter().copied().flatten().flat_map(|(of, all)| all.iter().map(move |one| (of, one))) {
            of.push(*sign);
            patterns.push(if word { format!("(?:^|[^a-z0-9])(?:{pattern})(?:$|[^a-z0-9])") } else { (*pattern).to_owned() });
        }
    }
    let all = DFA::builder()
        .configure(DFA::config().match_kind(MatchKind::All))
        .syntax(syntax::Config::new().unicode(false).utf8(false))
        .build_many(&patterns)
        .expect("each of them is a pattern");
    let known = Mutex::new(all.create_cache());
    Rules { of, all, known }
});

/// A letter as the patterns read it, each one byte: a small letter, a straight quote, a space for any gap. A capital
/// stands for what has none of its own, and X for all that no pattern asks about: so a pattern says `[a-z0-9_]`, not `\w`.
fn letter(c: char) -> u8 {
    match c {
        '\r' | '\u{2028}' | '\u{2029}' => b'\n',
        '\0'..='\x7f' => c.to_ascii_lowercase() as u8,
        '‘' | '’' => b'\'',
        '“' | '”' => b'"',
        '–' => b'D',
        'é' | 'É' => b'E',
        // Nothing to see.
        '\u{200b}'..='\u{200d}' | '\u{2060}' | '\u{feff}' => b'Z',
        // Greek, Cyrillic and Cherokee, which can stand in for ours.
        '\u{391}'..='\u{3c9}' | '\u{400}'..='\u{4ff}' | '\u{13a0}'..='\u{13ff}' | '\u{a640}'..='\u{a69f}' => b'L',
        _ if is_gap(c) => b' ',
        _ => b'X',
    }
}

/// The signs in a text.
pub struct Found<'a> {
    text: &'a str,
    signs: Vec<Of>,
}

pub fn found(text: &str) -> Found<'_> {
    let letters: Vec<u8> = text.chars().map(letter).collect();
    let mut met = PatternSet::new(RULES.of.len());
    let mut known = RULES.known.lock().unwrap();
    for at in (0..letters.len()).filter(|&at| at == 0 || !matches!(letters[at], b'a'..=b'z' | b'0'..=b'9')) {
        let from = Input::new(&letters).range(at..).anchored(Anchored::Yes);
        RULES.all.try_which_overlapping_matches(&mut known, &from, &mut met).expect("nothing makes a walk stop");
    }
    Found { text, signs: met.iter().map(|at| RULES.of[at]).collect() }
}

impl Found<'_> {
    pub fn has(&self, sign: Of) -> bool {
        self.signs.contains(&sign)
    }

    pub fn count(&self, sign: Of) -> usize {
        self.signs.iter().filter(|&&one| one == sign).count()
    }

    /// The first of someone's own words that is in the text, as a word of its own.
    pub fn first_word<'w>(&self, words: &[&'w str]) -> Option<&'w str> {
        if words.is_empty() {
            return None;
        }
        let text: String = fold(self.text).collect();
        let edge = |c: Option<char>| !c.is_some_and(|c| c.is_ascii_alphanumeric());
        words.iter().copied().find(|word| {
            let word: String = fold(word).collect();
            text.match_indices(&word).any(|(at, _)| edge(text[..at].chars().next_back()) && edge(text[at + word.len()..].chars().next()))
        })
    }
}
