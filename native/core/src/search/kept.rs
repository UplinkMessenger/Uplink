//! Messages kept to be searched again at each letter typed. They are handed over once, some at a time, and folded here.
use super::rows::{Asked, Hit, Matching, SearchFound, SearchRow, best};
use crate::text::{fold, is_gap};
use crate::{calls, wire};
use std::collections::HashMap;
use std::sync::atomic::{AtomicI64, AtomicU32, Ordering::Relaxed};
use std::sync::{Arc, LazyLock, Mutex, PoisonError, RwLock};

/// As many as a list of messages shows.
const MOST: usize = 60;

wire! {
    /// A message as it is searched.
    pub struct SearchMessage<'a> {
        pub at: i64,
        pub title: &'a str,
        /// What it is found by too: who said it, and where. None where that is what the one before it has.
        pub about: Option<&'a str>,
    }
}

calls! {
    aside {
        /// Begins to keep messages, and gives the number they are asked for by.
        pub fn search_open() -> u32 {
            static NEXT: AtomicU32 = AtomicU32::new(1);
            let number = NEXT.fetch_add(1, Relaxed);
            kept().insert(number, Arc::default());
            number
        }

        /// Keeps more, after those already there. Their places are counted from the first.
        pub fn search_add(search: u32, messages: Vec<SearchMessage>) {
            if let Some(kept) = find(search) {
                kept.messages.write().unwrap().add(messages);
            }
        }

        /// The sixty messages that best answer what was typed, as `Ranked` has them. `ask` is higher each time: once a
        /// later one has come this one is given up, and there is none.
        pub fn search_find(search: u32, typed: &str, ask: i64) -> Option<SearchFound> {
            let kept = find(search)?;
            kept.latest.fetch_max(ask, Relaxed);
            let messages = kept.messages.read().unwrap();
            messages.find(typed, || kept.latest.load(Relaxed) > ask)
        }

        /// Lets them go. One being searched is given up.
        pub fn search_close(search: u32) {
            if let Some(kept) = kept().remove(&search) {
                kept.latest.store(i64::MAX, Relaxed);
            }
        }
    }
}

#[derive(Default)]
struct Kept {
    messages: RwLock<Messages>,
    latest: AtomicI64,
}

fn kept() -> std::sync::MutexGuard<'static, HashMap<u32, Arc<Kept>>> {
    static KEPT: LazyLock<Mutex<HashMap<u32, Arc<Kept>>>> = LazyLock::new(Default::default);
    KEPT.lock().unwrap_or_else(PoisonError::into_inner)
}

fn find(search: u32) -> Option<Arc<Kept>> {
    kept().get(&search).cloned()
}

/// Every message's text, one after the other: its title as it was written where folding changed it, then its title and
/// what is about it, folded.
#[derive(Default)]
struct Messages {
    text: String,
    each: Vec<Message>,
    /// Where in the text what is about the last one is.
    about: (usize, usize),
}

struct Message {
    at: i64,
    title: u32,
    folded: u32,
    about: u32,
    end: u32,
}

impl Messages {
    fn add(&mut self, messages: Vec<SearchMessage>) {
        let place = |at: usize| u32::try_from(at).expect("four thousand million letters");
        self.each.reserve(messages.len());
        for message in messages {
            let title = self.text.len();
            self.text.push_str(message.title);
            self.text.extend(fold(message.title));
            let half = title + message.title.len();
            let folded = if self.text[title..half] == self.text[half..] {
                self.text.truncate(half);
                title
            } else {
                half
            };
            let about = self.text.len();
            self.text.push('\n');
            match message.about {
                Some(about) => self.text.extend(fold(about)),
                None => self.text.extend_from_within(self.about.0..self.about.1),
            }
            self.about = (about + 1, self.text.len());
            let [title, folded, about, end] = [title, folded, about, self.text.len()].map(place);
            self.each.push(Message { at: message.at, title, folded, about, end });
        }
    }

    fn row(&self, message: &Message) -> SearchRow<'_> {
        let some = |from: u32, to: u32| &self.text[from as usize..to as usize];
        SearchRow {
            group: 0,
            at: message.at,
            // Where folding changed nothing they are the same.
            title: some(message.title, if message.title == message.folded { message.about } else { message.folded }),
            text: some(message.folded, message.about),
            about: some(message.folded, message.end),
        }
    }

    fn find(&self, typed: &str, given_up: impl Fn() -> bool) -> Option<SearchFound> {
        let query: String = fold(typed.trim_matches(is_gap)).collect();
        let asked = Asked::new(&query, query.split(is_gap).filter(|word| !word.is_empty()));
        let mut hits: Vec<Hit> = Vec::new();
        for (n, some) in self.each.chunks(64).enumerate() {
            if given_up() {
                return None;
            }
            let found = some.iter().enumerate().filter_map(|(i, message)| asked.hit(Matching::Ranked, n * 64 + i, &self.row(message)));
            hits.extend(found);
        }
        (!given_up()).then(|| best(hits, Matching::Ranked, MOST))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn message<'a>(at: i64, title: &'a str, about: Option<&'a str>) -> SearchMessage<'a> {
        SearchMessage { at, title, about }
    }

    #[test]
    fn found_as_typed_in_batches_with_what_is_about_them_said_once() {
        let search = search_open();
        search_add(search, vec![message(1, "Meet BÉTA at ‘noon’", Some("Mina\nHarbor")), message(2, "beta", None)]);
        search_add(search, vec![message(3, "İstanbul", None), message(4, "Later", Some("Kai\nharbour"))]);
        let places = |typed: &str, ask| search_find(search, typed, ask).map(|found| found.places);
        assert_eq!(places("'NOON'", 1), Some(vec![0]));
        assert_eq!(places("béta", 2), Some(vec![0]));
        assert_eq!(places("istanbul", 3), Some(vec![2]));
        assert_eq!(places("harbor  mina", 4), Some(vec![2, 1, 0]));
        assert_eq!(places("", 5), Some(vec![3, 2, 1, 0]));
        // One asked before that comes late is not answered any more.
        assert_eq!(places("beta", 4), None);
        search_close(search);
        assert_eq!(places("beta", 6), None);
        search_close(search);
        search_add(search, vec![]);
    }

    #[test]
    fn a_message_is_kept_twice_only_where_folding_changes_it() {
        let mut messages = Messages::default();
        messages.add(vec![message(0, "plain", Some("A")), message(0, "Not", None), message(0, "", Some(""))]);
        assert_eq!(messages.text, "plain\naNotnot\na\n");
        let rows: Vec<_> = messages.each.iter().map(|one| messages.row(one)).collect();
        assert_eq!(
            rows.iter().map(|row| (row.title, row.text, row.about)).collect::<Vec<_>>(),
            [("plain", "plain", "plain\na"), ("Not", "not", "not\na"), ("", "", "\n"),]
        );
    }

    #[test]
    fn only_the_best_are_given_and_all_are_counted() {
        let mut messages = Messages::default();
        messages.add((0..=MOST as i64).map(|i| message(if i == MOST as i64 { i64::MAX } else { i64::MIN }, "A", Some(""))).collect());
        let found = messages.find("a", || false).unwrap();
        assert_eq!((found.total as usize, found.places[0] as usize), (MOST + 1, MOST));
        assert_eq!(found.places[1..], (0..MOST as u32 - 1).collect::<Vec<_>>());
        assert_eq!(messages.find("a", || true), None);
    }
}
