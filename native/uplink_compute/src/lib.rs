//! Messages ranking. Keep the C boundary separate from the safe ranking code.
#![deny(unsafe_code)]

#[allow(unsafe_code)]
mod ffi;

use std::cmp::Ordering;
use std::collections::{BinaryHeap, HashMap};
use std::sync::atomic::{AtomicBool, Ordering::Relaxed};

pub const LIMIT: usize = 60;

/// Opaque identifiers allocated by the caller. A revision changes for every
/// replacement or deletion, even if the number of candidates stays the same.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct SnapshotId {
    pub profile_epoch: u64,
    pub revision: u64,
}

/// Dart supplies the folded strings. A Rust lowercase or whitespace split
/// would make platform-specific changes to the ranking contract.
#[derive(Clone)]
pub struct Message {
    pub id: u64,
    pub at_ms: i64,
    pub title: String,
    pub folded_title: String,
    pub folded_search: String,
}

pub struct Query<'a> {
    pub snapshot: SnapshotId,
    pub request: u64,
    pub folded: &'a str,
    pub terms: &'a [&'a str],
}

#[derive(Debug, PartialEq, Eq)]
pub struct Matches {
    pub snapshot: SnapshotId,
    pub request: u64,
    pub total: usize,
    pub ids: Vec<u64>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Interrupted {
    WrongSnapshot,
    Cancelled,
}

pub struct Index {
    snapshot: SnapshotId,
    messages: Vec<Message>,
}

impl Index {
    pub fn new(snapshot: SnapshotId, input: impl IntoIterator<Item = Message>) -> Self {
        // Dart's insertion-ordered map keeps the original position of an
        // updated ID. Drop the temporary lookup before serving queries.
        let input = input.into_iter();
        let mut messages = Vec::with_capacity(input.size_hint().0);
        let mut slots = HashMap::with_capacity(messages.capacity());
        for row in input {
            let pos = *slots.entry(row.id).or_insert(messages.len());
            if pos == messages.len() {
                messages.push(row);
            } else {
                messages[pos] = row;
            }
        }
        Self { snapshot, messages }
    }

    /// Call from a worker. The caller retains a per-request flag that another
    /// thread can set, and must check all reply identifiers before publishing.
    pub fn find(&self, query: &Query<'_>, cancel: &AtomicBool) -> Result<Matches, Interrupted> {
        self.scan(query, || cancel.load(Relaxed))
    }

    fn scan(
        &self,
        query: &Query<'_>,
        cancelled: impl Fn() -> bool,
    ) -> Result<Matches, Interrupted> {
        if query.snapshot != self.snapshot {
            return Err(Interrupted::WrongSnapshot);
        }
        let mut best = BinaryHeap::with_capacity(LIMIT);
        let mut total = 0;
        for (position, row) in self.messages.iter().enumerate() {
            if position % 64 == 0 && cancelled() {
                return Err(Interrupted::Cancelled);
            }
            let Some(score) = row.rank(query) else {
                continue;
            };
            total += 1;
            let hit = Hit {
                score,
                position,
                at_ms: row.at_ms,
                title: &row.title,
                id: row.id,
            };
            if best.len() < LIMIT {
                best.push(hit);
            } else if hit < *best.peek().unwrap() {
                *best.peek_mut().unwrap() = hit;
            }
        }
        if cancelled() {
            return Err(Interrupted::Cancelled);
        }
        Ok(Matches {
            snapshot: self.snapshot,
            request: query.request,
            total,
            ids: best
                .into_sorted_vec()
                .into_iter()
                .map(|hit| hit.id)
                .collect(),
        })
    }
}

impl Message {
    fn rank(&self, q: &Query<'_>) -> Option<u8> {
        if q.folded.is_empty() {
            Some(0)
        } else if self.folded_title == q.folded {
            Some(4)
        } else if self.folded_title.starts_with(q.folded) {
            Some(3)
        } else if self.folded_title.contains(q.folded) {
            Some(2)
        } else if q.terms.iter().all(|term| self.folded_search.contains(term)) {
            Some(1)
        } else {
            None
        }
    }
}

// Smaller is better, so the heap exposes the last retained result.
// Only Messages enter the pilot. All candidates have the same kind.
#[derive(Eq, PartialEq)]
struct Hit<'a> {
    score: u8,
    position: usize,
    at_ms: i64,
    title: &'a str,
    id: u64,
}

impl Ord for Hit<'_> {
    fn cmp(&self, other: &Self) -> Ordering {
        other
            .score
            .cmp(&self.score)
            .then_with(|| other.at_ms.cmp(&self.at_ms))
            .then_with(|| self.title.encode_utf16().cmp(other.title.encode_utf16()))
            .then_with(|| self.position.cmp(&other.position))
            .then_with(|| self.id.cmp(&other.id))
    }
}

impl PartialOrd for Hit<'_> {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}
