//! Short-lived searches over changing rows, in Dart UTF-16 code units.
//! Borrow the caller's packet directly, including lone surrogates. Only
//! the stable message corpus needs a persistent UTF-8 index.
use std::cmp::{Ordering, Reverse};
use std::collections::HashSet;

type Text<'a> = &'a [u16];

struct Reader<'a>(Text<'a>);

impl<'a> Reader<'a> {
    fn word(&mut self) -> Option<u32> {
        let (pair, rest) = self.0.split_at_checked(2)?;
        self.0 = rest;
        Some(u32::from(pair[0]) | u32::from(pair[1]) << 16)
    }

    fn text(&mut self) -> Option<Text<'a>> {
        let len = self.word()? as usize;
        let (text, rest) = self.0.split_at_checked(len)?;
        self.0 = rest;
        Some(text)
    }
}

// These discriminants are shared with MatchMode in palette_types.dart.
#[derive(Clone, Copy, PartialEq)]
enum Mode {
    Ranked,
    AllMatches,
    Phrase,
    Terms,
    Classic,
    Options,
    Exact,
    Conversation,
}

struct Candidate<'a> {
    group: i32,
    date: i64,
    title: Text<'a>,
    text: Text<'a>,
    other: Text<'a>,
}

fn contains(value: Text<'_>, needle: Text<'_>) -> bool {
    needle.is_empty() || value.windows(needle.len()).any(|w| w == needle)
}

fn word(c: u16) -> bool {
    c <= 127 && ((c as u8).is_ascii_alphanumeric() || c == 95)
}

// The classic menu's word boundary uses the ECMAScript ASCII word set.
fn tier(row: &Candidate<'_>, term: Text<'_>) -> Option<u8> {
    if row.text.starts_with(term) {
        return Some(0);
    }
    let mut substring = false;
    for (i, w) in row.text.windows(term.len()).enumerate() {
        if w == term {
            if i > 0 && word(row.text[i - 1]) != word(term[0]) {
                return Some(1);
            }
            substring = true;
        }
    }
    if substring {
        Some(2)
    } else if contains(row.other, term) {
        Some(3)
    } else {
        None
    }
}

impl Candidate<'_> {
    fn score(&self, mode: Mode, q: Text<'_>, terms: &[Text<'_>]) -> Option<(u8, bool)> {
        let yes = |matches: bool| matches.then_some((0, false));
        match mode {
            Mode::Ranked | Mode::AllMatches => {
                let score = if q.is_empty() {
                    0
                } else if self.text == q {
                    4
                } else if self.text.starts_with(q) {
                    3
                } else if contains(self.text, q) {
                    2
                } else if terms.iter().all(|t| contains(self.other, t)) {
                    1
                } else {
                    return None;
                };
                Some((score, false))
            }
            Mode::Phrase => {
                yes(self.group != 0 || contains(self.text, q) || contains(self.other, q))
            }
            Mode::Exact => yes(self.text == q || self.other == q),
            Mode::Options => yes(self.other == q || contains(self.text, q)),
            Mode::Conversation => yes(contains(self.text, q)
                || contains(self.other, q)
                || terms
                    .first()
                    .is_some_and(|digits| digits.len() >= 3 && contains(self.title, digits))),
            Mode::Terms => {
                if !terms
                    .iter()
                    .all(|t| contains(self.text, t) || contains(self.other, t))
                {
                    return None;
                }
                Some((
                    u8::from(terms.first().is_some_and(|t| self.text.starts_with(t))),
                    false,
                ))
            }
            Mode::Classic => {
                let mut worst = 0;
                let mut keyword = !terms.is_empty();
                for term in terms {
                    let t = tier(self, term)?;
                    keyword &= t == 3;
                    worst = worst.max(t);
                }
                Some((worst, keyword))
            }
        }
    }
}

struct Hit<'a> {
    slot: u32,
    score: u8,
    group: i32,
    date: i64,
    title: Text<'a>,
    keyword: bool,
}

impl Hit<'_> {
    fn compare(&self, b: &Self, mode: Mode) -> Ordering {
        match mode {
            Mode::Classic => (self.group, self.score).cmp(&(b.group, b.score)),
            Mode::Terms => b.score.cmp(&self.score),
            _ => (
                Reverse(self.score),
                self.group,
                Reverse(self.date),
                self.title,
            )
                .cmp(&(Reverse(b.score), b.group, Reverse(b.date), b.title)),
        }
        .then_with(|| self.slot.cmp(&b.slot))
    }
}

// Packet header: mode, limit (zero means uncapped), rows, query, term count.
// Each row has a group, a signed timestamp, title, normalized text and metadata.
// The output starts with the total before limiting. Bit 31 marks a keyword hit.
pub(super) fn select(input: &[u16], out: &mut [u32]) -> Option<usize> {
    let mut r = Reader(input);
    let mode = match r.word()? {
        0 => Mode::Ranked,
        1 => Mode::AllMatches,
        2 => Mode::Phrase,
        3 => Mode::Terms,
        4 => Mode::Classic,
        5 => Mode::Options,
        6 => Mode::Exact,
        7 => Mode::Conversation,
        _ => return None,
    };
    let limit = r.word()? as usize;
    let count = r.word()? as usize;
    if count > 250_000 || out.len() <= count {
        return None;
    }
    let q = r.text()?;
    let n = r.word()? as usize;
    if n > r.0.len() / 3 {
        return None;
    }
    let mut terms = Vec::with_capacity(n);
    for _ in 0..n {
        let term = r.text()?;
        if term.is_empty() {
            return None;
        }
        terms.push(term);
    }
    let mut hits = Vec::with_capacity(count);
    for slot in 0..count {
        let group = r.word()? as i32;
        let date = i64::from(r.word()?) | (i64::from(r.word()?) << 32);
        let row = Candidate {
            group,
            date,
            title: r.text()?,
            text: r.text()?,
            other: r.text()?,
        };
        if let Some((score, keyword)) = row.score(mode, q, &terms) {
            hits.push(Hit {
                slot: slot as u32,
                score,
                group,
                date: row.date,
                title: row.title,
                keyword,
            });
        }
    }
    if !r.0.is_empty() {
        return None;
    }
    out[0] = hits.len() as u32;
    let truncate = limit != 0 && hits.len() > limit;
    if matches!(mode, Mode::Ranked | Mode::Options | Mode::Classic)
        || (mode == Mode::Terms && truncate)
    {
        let cmp = |a: &Hit<'_>, b: &Hit<'_>| a.compare(b, mode);
        if truncate {
            hits.select_nth_unstable_by(limit, cmp);
            hits.truncate(limit);
        }
        hits.sort_unstable_by(cmp);
    } else if truncate {
        hits.truncate(limit);
    }
    for (slot, hit) in out[1..].iter_mut().zip(&hits) {
        *slot = hit.slot | (u32::from(hit.keyword) << 31);
    }
    Some(hits.len() + 1)
}

// Each group is an ordered union of posting lists. Intersect starting with
// the smallest union so equal-ranked results retain the original tie order.
pub(super) fn facets(mut input: &[u32], out: &mut [u32]) -> Option<usize> {
    let mut groups = Vec::new();
    while !input.is_empty() {
        let (&lists, rest) = input.split_first()?;
        // There are seven filter dimensions. Reject empty or unbounded
        // group headers before allocating an intersection.
        if lists == 0 || groups.len() == 7 {
            return None;
        }
        input = rest;
        let mut seen = HashSet::new();
        let mut ids = Vec::new();
        for _ in 0..lists {
            let (&count, rest) = input.split_first()?;
            let (rows, tail) = rest.split_at_checked(count as usize)?;
            input = tail;
            for &id in rows {
                if id as usize >= out.len() {
                    return None;
                }
                if seen.insert(id) {
                    ids.push(id);
                }
            }
        }
        groups.push((ids, seen));
    }
    groups.sort_by_key(|(ids, _)| ids.len());
    let ((first, _), others) = groups.split_first()?;
    let mut n = 0;
    for &id in first {
        if others.iter().all(|(_, set)| set.contains(&id)) {
            out[n] = id;
            n += 1;
        }
    }
    Some(n)
}

// Each value gets a count and the first four examples, before display limits.
pub(super) fn counts(input: &[u32], out: &mut [u32]) -> Option<usize> {
    if !input.len().is_multiple_of(2) {
        return None;
    }
    out.fill(0);
    for pair in input.chunks_exact(2) {
        let start = (pair[0] as usize).checked_mul(5)?;
        let row = out.get_mut(start..)?.get_mut(..5)?;
        row[0] += 1;
        if row[0] <= 4 {
            row[row[0] as usize] = pair[1];
        }
    }
    Some(out.len())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn word(out: &mut Vec<u16>, n: u32) {
        out.extend([n as u16, (n >> 16) as u16]);
    }
    fn text(out: &mut Vec<u16>, s: &[u16]) {
        word(out, s.len() as u32);
        out.extend(s);
    }

    #[test]
    fn mixed_rows_break_ties_by_kind_time_title_and_position() {
        let mut buf = Vec::new();
        for n in [0, 4, 6] {
            word(&mut buf, n);
        }
        text(&mut buf, &[97]);
        word(&mut buf, 1);
        text(&mut buf, &[97]);
        for (kind, date, title) in [
            (2, 50_i64, 65),
            (1, -1, 65),
            (1, 50, 66),
            (1, 50, 65),
            (1, 50, 65),
            (1, 50, 0xd800),
        ] {
            word(&mut buf, kind);
            word(&mut buf, date as u32);
            word(&mut buf, (date >> 32) as u32);
            text(&mut buf, &[title]);
            text(&mut buf, &[97]);
            text(&mut buf, &[]);
        }
        let mut out = [0; 7];
        for cut in 0..buf.len() {
            assert!(select(&buf[..cut], &mut out).is_none());
        }
        assert_eq!(select(&buf, &mut out), Some(5));
        assert_eq!(&out[..5], &[6, 3, 4, 2, 5]);
        assert!(select(&buf, &mut out[..4]).is_none());
        buf.push(0);
        assert!(select(&buf, &mut out).is_none());
    }

    #[test]
    fn invalid_postings_and_truncated_counts_are_rejected() {
        let mut out = [0; 10];
        assert_eq!(
            facets(&[2, 3, 1, 3, 6, 2, 3, 0, 1, 2, 3, 1], &mut out),
            Some(2)
        );
        assert_eq!(&out[..2], &[3, 1]);
        for input in [&[1, 1, 10][..], &[1, 2, 1], &[0], &[1], &[]] {
            assert_eq!(facets(input, &mut out), None);
        }
        assert_eq!(counts(&[1], &mut out), None);
        assert_eq!(counts(&[u32::MAX, 0], &mut out), None);
        assert_eq!(counts(&[1, 5, 1, 4, 1, 3, 1, 2, 1, 1], &mut out), Some(10));
        assert_eq!(&out[5..], &[5, 5, 4, 3, 2]);
    }
}
