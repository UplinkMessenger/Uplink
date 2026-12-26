//! Cuts a chat into the sections of its map (lib/topics/chat_topics.dart), and finds those about the same thing. Words
//! come as numbers: which ones count, what a question is and when a day begins are Dart's to say.
use crate::{calls, wire};
use std::collections::HashMap;

wire! {
    /// How a chat is cut.
    pub struct TopicRules {
        /// The fewest messages a section is ended after, but for a day, a long pause or a bookmark.
        pub fewest: u32,
        /// The most it has.
        pub most: u32,
        /// How many of the newest messages are read for what they are about.
        pub reach: u32,
        /// Only our own messages begin a section: a chat with an assistant.
        pub turns: bool,
    }
    /// What the map goes by in a message.
    pub struct TopicMark {
        pub at: i64,
        /// Someone else wrote the one before.
        pub turn: bool,
        pub mine: bool,
        /// Ends on a question.
        pub asks: bool,
        /// The first of its day.
        pub day: bool,
        pub bookmark: bool,
        /// The place after the last message of a fold that begins here; 0 where none does.
        pub fold: u32,
    }
    /// A section, from where the one before it ended.
    pub struct TopicSection {
        /// The place after its last message.
        pub end: u32,
        /// The same for all sections about the same thing.
        pub group: u32,
    }
}

calls! {
    now {
        /// Cuts a chat, given oldest first, into sections. `words` are those of its newest messages, the last of them
        /// the newest's: as many as `reach`, and five more to look back on.
        pub fn topic_sections(rules: TopicRules, marks: Vec<TopicMark>, words: Vec<Vec<u32>>) -> Vec<TopicSection> {
            let mut chat = Chat::new(&rules, &marks, &words);
            let mut found = Vec::new();
            let mut groups = HashMap::new();
            let (mut start, mut next) = (0, 0);
            for j in 1..=marks.len() {
                if j < marks.len() && !chat.breaks(start, j) {
                    continue;
                }
                let mut fresh = || {
                    next += 1;
                    next - 1
                };
                let group = match chat.subject(start, j) {
                    Some(subject) => *groups.entry(subject).or_insert_with(fresh),
                    None => fresh(),
                };
                found.push(TopicSection { end: j as u32, group });
                start = j;
            }
            found
        }
    }
}

const MINUTE: i64 = 60_000;
/// A silence that ends a section whatever is said after it, and one that ends a section of some length.
const LONG_PAUSE: i64 = 20 * MINUTE;
const PAUSE: i64 = 5 * MINUTE;

struct Chat<'a> {
    rules: &'a TopicRules,
    marks: &'a [TopicMark],
    words: &'a [Vec<u32>],
    /// The first message whose words are known, and the first whose section is read for what it is about.
    first: usize,
    recent: usize,
    /// How often each word was met in the messages last counted, and which were.
    counts: Vec<u32>,
    met: Vec<u32>,
}

impl<'a> Chat<'a> {
    fn new(rules: &'a TopicRules, marks: &'a [TopicMark], words: &'a [Vec<u32>]) -> Self {
        let most = words.iter().flatten().max().map_or(0, |&word| word as usize + 1);
        Self {
            rules,
            marks,
            words,
            first: marks.len().checked_sub(words.len()).expect("no more words than messages"),
            recent: marks.len().saturating_sub(rules.reach as usize),
            counts: vec![0; most],
            met: Vec::new(),
        }
    }

    fn words(&self, j: usize) -> &'a [u32] {
        j.checked_sub(self.first).map_or(&[], |j| &self.words[j])
    }

    /// Whether the section that began at `start` ends before `j`.
    fn breaks(&mut self, start: usize, j: usize) -> bool {
        let (rules, mark, last) = (self.rules, &self.marks[j], &self.marks[j - 1]);
        let fold = self.marks[start].fold as usize;
        if j < fold {
            return false;
        }
        let (size, gap) = (j - start, mark.at - last.at);
        if j == fold || mark.fold != 0 || mark.bookmark || size >= rules.most as usize {
            return true;
        }
        if rules.turns {
            return mark.mine;
        }
        if mark.day || gap >= LONG_PAUSE {
            return true;
        }
        // An answer stays with its question, while there is room.
        if size < rules.fewest as usize || (mark.turn && last.asks && !mark.asks) {
            return false;
        }
        let full = size >= (rules.most - rules.fewest) as usize && mark.turn && !last.asks;
        gap >= PAUSE || full || self.changes(start, j, mark.turn && mark.asks && !last.asks)
    }

    /// Whether `j` begins something else than the few messages before it were about: on both sides it has to be seen,
    /// so that no greeting, odd word or single aside makes a section. A question is enough of a sign by itself.
    fn changes(&mut self, start: usize, j: usize, question: bool) -> bool {
        if j < self.recent {
            return question;
        }
        let said = self.words(j);
        let highest = self.count(start.max(j.saturating_sub(5)), j);
        let before = |word: &u32| self.counts[*word as usize];
        if said.is_empty() || said.iter().any(|word| before(word) > 0) {
            return false;
        }
        if question || highest < 2 {
            return question;
        }
        // A word of it has to come again, and nothing the talk was about before.
        let mut again = false;
        for k in (j + 1..self.marks.len()).take(4) {
            if self.marks[k].at - self.marks[k - 1].at >= LONG_PAUSE {
                break;
            }
            for word in self.words(k) {
                if before(word) >= 2 {
                    return false;
                }
                again |= said.contains(word);
            }
        }
        again
    }

    /// The words a section says most, if any more than once. Two sections with the same are about the same thing.
    fn subject(&mut self, start: usize, end: usize) -> Option<Vec<u32>> {
        if start < self.recent {
            return None;
        }
        let highest = self.count(start, end);
        if highest == 0 || (highest == 1 && end - start != 1) {
            return None;
        }
        let mut most: Vec<u32> = self.met.iter().copied().filter(|&word| self.counts[word as usize] == highest).collect();
        most.sort_unstable();
        Some(most)
    }

    /// Counts the words of `start..end`, each once a message, and gives the highest count.
    fn count(&mut self, start: usize, end: usize) -> u32 {
        for word in self.met.drain(..) {
            self.counts[word as usize] = 0;
        }
        let mut highest = 0;
        for j in start..end {
            for &word in self.words(j) {
                let n = &mut self.counts[word as usize];
                if *n == 0 {
                    self.met.push(word);
                }
                *n += 1;
                highest = highest.max(*n);
            }
        }
        highest
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const NOTHING: TopicMark = TopicMark { at: 0, turn: false, mine: false, asks: false, day: false, bookmark: false, fold: 0 };

    fn cut(fewest: u32, most: u32, turns: bool, marks: Vec<TopicMark>, words: Vec<Vec<u32>>) -> Vec<(u32, u32)> {
        let reach = words.len() as u32;
        topic_sections(TopicRules { fewest, most, reach, turns }, marks, words).iter().map(|s| (s.end, s.group)).collect()
    }

    #[test]
    fn the_same_subject_is_the_same_whole_set_of_words() {
        let words = vec![vec![1, 2], vec![1], vec![2, 1], vec![]];
        assert_eq!(cut(1, 1, false, vec![NOTHING; 4], words), [(1, 0), (2, 1), (3, 0), (4, 2)]);
        assert_eq!(cut(1, 1, false, vec![], vec![]), []);
    }

    #[test]
    fn a_fold_is_one_section_whatever_is_in_it() {
        let marks =
            vec![NOTHING, TopicMark { fold: 4, ..NOTHING }, TopicMark { mine: true, ..NOTHING }, TopicMark { bookmark: true, ..NOTHING }, NOTHING];
        assert_eq!(cut(1, 2, true, marks, vec![vec![]; 5]), [(1, 0), (4, 1), (5, 2)]);
    }

    #[test]
    fn pauses_and_questions() {
        let at = |minutes: i64, turn, asks| TopicMark { at: minutes * MINUTE, turn, asks, ..NOTHING };
        // Five quiet minutes end a section of enough messages, twenty any.
        assert_eq!(
            cut(2, 9, false, vec![at(0, false, false), at(20, false, false), at(26, false, false), at(32, false, false)], vec![]),
            [(1, 0), (3, 1), (4, 2)]
        );
        // An answer that took its time stays with the question.
        assert_eq!(cut(1, 9, false, vec![at(0, false, true), at(6, true, false)], vec![]), [(2, 0)]);
    }
}
