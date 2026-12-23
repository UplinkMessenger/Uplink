//! Chat map segmentation. Dart supplies local calendar and language facts,
//! plus per-request IDs for normalized words from recent messages. No text
//! or pointers are retained after a call.
use std::collections::HashMap;

// The lower bits describe a spoken message relative to its predecessor.
// The remaining bits hold an exclusive fold end (zero for no fold).
const MINE: u32 = 1;
const NEW_SPEAKER: u32 = 2;
const QUESTION: u32 = 4;
const DAY: u32 = 8;
const BOOKMARK: u32 = 16;
const LONG_PAUSE: u32 = 32;
const BREAK: u32 = 64;
const FOLD_SHIFT: u32 = 7;

struct Terms<'a> {
    first: usize,
    recent: usize,
    words: Vec<&'a [u32]>,
    counts: Vec<u32>,
    used: Vec<u32>,
}

impl<'a> Terms<'a> {
    fn read(count: usize, reach: usize, mut packet: &'a [u32]) -> Option<Self> {
        let recent = count.saturating_sub(reach);
        // Detecting a change at the reach boundary needs five older rows.
        let first = recent.saturating_sub(5);
        // Each recent message has a word count, then its unique word IDs.
        let slots = packet.len().checked_sub(count - first)?;
        let mut words = Vec::with_capacity(count - first);
        for _ in first..count {
            let (&size, rest) = packet.split_first()?;
            let (ids, tail) = rest.split_at_checked(size as usize)?;
            if ids.iter().any(|&id| id as usize >= slots) {
                return None;
            }
            words.push(ids);
            packet = tail;
        }
        if !packet.is_empty() {
            return None;
        }
        Some(Self {
            first,
            recent,
            words,
            counts: vec![0; slots],
            used: Vec::new(),
        })
    }

    fn at(&self, j: usize) -> &[u32] {
        if j < self.first {
            return &[];
        }
        self.words[j - self.first]
    }

    // Reuse one frequency table for the short look-behind and for section
    // subjects. Clear only the IDs touched by the previous range.
    fn tally(&mut self, start: usize, end: usize) -> u32 {
        for id in self.used.drain(..) {
            self.counts[id as usize] = 0;
        }
        let mut highest = 0;
        for j in start.max(self.first)..end {
            for &id in self.words[j - self.first] {
                let n = &mut self.counts[id as usize];
                if *n == 0 {
                    self.used.push(id);
                }
                *n += 1;
                highest = highest.max(*n);
            }
        }
        highest
    }

    fn changed(&mut self, marks: &[u32], start: usize, j: usize, question: bool) -> bool {
        if j < self.recent {
            return question;
        }
        if self.at(j).is_empty() {
            return false;
        }
        let highest = self.tally(start.max(j.saturating_sub(5)), j);
        let current = self.at(j);
        if current.iter().any(|&id| self.counts[id as usize] != 0) {
            return false;
        }
        if question || highest < 2 {
            return question;
        }
        // Require a new word to recur, with no return to the previous subject.
        let mut recur = false;
        for (offset, &flags) in marks[j + 1..].iter().take(4).enumerate() {
            if flags & LONG_PAUSE != 0 {
                break;
            }
            for &id in self.at(j + 1 + offset) {
                if self.counts[id as usize] >= 2 {
                    return false;
                }
                recur |= current.contains(&id);
            }
        }
        recur
    }

    fn subject(&mut self, start: usize, end: usize) -> Option<Vec<u32>> {
        if start < self.recent {
            return None;
        }
        let highest = self.tally(start, end);
        if highest == 0 || (highest == 1 && end - start != 1) {
            return None;
        }
        // Only equality matters. Sorting the complete set of tied IDs gives
        // the same grouping as sorting the corresponding normalized words.
        let mut subject: Vec<u32> = self
            .used
            .iter()
            .copied()
            .filter(|&id| self.counts[id as usize] == highest)
            .collect();
        subject.sort_unstable();
        Some(subject)
    }
}

// Header: speech count, minimum and maximum section sizes, recent reach,
// assistant-turn mode. Then one packed mark per message, then recent terms.
// Return (exclusive end, first-seen group) pairs in oldest-first order.
fn sections(input: &[u32], out: &mut [u32]) -> Option<usize> {
    let (&[count, fewest, most, reach, turns], packet) = input.split_first_chunk()?;
    let count = count as usize;
    if count == 0 || count > out.len() / 2 || fewest == 0 || most < fewest || turns > 1 {
        return None;
    }
    let (marks, words) = packet.split_at_checked(count)?;
    if reach > 400 || words.len() > (400 + 5) * 257 {
        return None;
    }
    let mut terms = Terms::read(count, reach as usize, words)?;
    let mut subjects = HashMap::new();
    let mut next = 0;
    let mut written = 0;
    let mut start = 0;
    for j in 1..=count {
        if j != count {
            let mark = marks[j];
            let end = (marks[start] >> FOLD_SHIFT) as usize;
            let size = j - start;
            if j < end {
                continue;
            }
            let hard = if turns == 1 { MINE } else { DAY | LONG_PAUSE };
            if j != end
                && mark >> FOLD_SHIFT == 0
                && size < most as usize
                && mark & (hard | BOOKMARK) == 0
            {
                if turns == 1 || size < fewest as usize {
                    continue;
                }
                let new_turn = mark & NEW_SPEAKER != 0;
                let asked = marks[j - 1] & QUESTION != 0;
                let asks = mark & QUESTION != 0;
                // Keep a direct answer beside its question when there is room.
                if new_turn && asked && !asks {
                    continue;
                }
                let turn_break = size >= (most - fewest) as usize && new_turn && !asked;
                if mark & BREAK == 0
                    && !turn_break
                    && !terms.changed(marks, start, j, new_turn && asks && !asked)
                {
                    continue;
                }
            }
        }
        let mut assign = || {
            let group = next;
            next += 1;
            group
        };
        let group = match terms.subject(start, j) {
            Some(key) => *subjects.entry(key).or_insert_with(assign),
            None => assign(),
        };
        out[written] = j as u32;
        out[written + 1] = group;
        written += 2;
        start = j;
    }
    Some(written)
}

/// Borrow a single map packet, returning the number of output words or -1.
///
/// # Safety
/// Input and output must be disjoint, aligned buffers valid for their
/// respective lengths in u32s throughout this call.
#[allow(unsafe_code)]
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_topics_v1_sections(
    input: *const u32,
    len: usize,
    output: *mut u32,
    capacity: usize,
) -> i32 {
    std::panic::catch_unwind(|| {
        if input.is_null()
            || output.is_null()
            || !input.is_aligned()
            || !output.is_aligned()
            || len > 8 << 20
            || capacity > 8 << 20
        {
            return None;
        }
        // SAFETY: the caller owns both arrays, and their byte sizes fit isize
        // on all targets, including 32-bit Android.
        let packet = unsafe { std::slice::from_raw_parts(input, len) };
        let out = unsafe { std::slice::from_raw_parts_mut(output, capacity) };
        sections(packet, out).and_then(|n| i32::try_from(n).ok())
    })
    .ok()
    .flatten()
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recurring_subjects_require_all_tied_words() {
        let input = [4, 1, 1, 4, 0, 0, 0, 0, 0, 2, 1, 2, 1, 2, 2, 2, 1, 0];
        let mut out = [0; 8];
        assert_eq!(sections(&input, &mut out), Some(8));
        assert_eq!(out, [1, 0, 2, 1, 3, 0, 4, 2]);
        for cut in 0..input.len() {
            assert_eq!(sections(&input[..cut], &mut out), None);
        }
        assert_eq!(sections(&input, &mut out[..6]), None);
        let mut invalid = input;
        invalid[10] = u32::MAX;
        assert_eq!(sections(&invalid, &mut out), None);
    }

    #[test]
    fn pinned_runs_override_turns_and_pauses() {
        let input = [
            5,
            1,
            2,
            5,
            1,
            0,
            4 << FOLD_SHIFT,
            MINE,
            BOOKMARK,
            0,
            0,
            0,
            0,
            0,
            0,
        ];
        let mut out = [0; 10];
        assert_eq!(sections(&input, &mut out), Some(6));
        assert_eq!(out[..6], [1, 0, 4, 1, 5, 2]);
    }
}
