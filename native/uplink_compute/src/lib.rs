//! Uplink's native compute library. Keep the C boundary separate from safe computation.
#![deny(unsafe_code)]

// The file worker calls back into Dart for reads on the same thread.
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod digest;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod file_chunk;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod peers;

#[allow(unsafe_code)]
mod ffi;
mod palette;

// Limit these operations to the supported platforms. Other targets keep native search.
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod assistant_picture;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod chronology;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod cold_restore;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod encoded_length;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod history;

#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod profile_image;

#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod recap;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod recording;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod sticker;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod thumbnails;
#[cfg(any(
    test,
    target_os = "macos",
    target_os = "windows",
    target_os = "android"
))]
mod topics;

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

// One contiguous string stores the original title (only if it differs),
// followed by the folded title and its metadata. Offsets are byte boundaries
// of UTF-8 strings. No per-field allocations survive appending a batch.
struct Entry {
    id: u64,
    at_ms: i64,
    original: u32,
    search: u32,
    title_len: u32,
    end: u32,
}

pub struct Index {
    snapshot: SnapshotId,
    messages: Vec<Entry>,
    text: String,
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
        let mut index = Self::with_capacity(snapshot, messages.len());
        for row in messages {
            let suffix = row
                .folded_search
                .strip_prefix(&row.folded_title)
                .expect("title must prefix search text");
            index.push(
                row.id,
                row.at_ms,
                &row.title,
                Some(&row.folded_title),
                suffix,
            );
        }
        index
    }

    fn with_capacity(snapshot: SnapshotId, count: usize) -> Self {
        Self {
            snapshot,
            messages: Vec::with_capacity(count),
            text: String::with_capacity((count * 96).min(4 << 20)),
        }
    }

    // The wire format omits the folded copy for ASCII titles. For all other
    // text Dart's case conversion and quote normalization are authoritative.
    fn push(&mut self, id: u64, at_ms: i64, title: &str, folded: Option<&str>, suffix: &str) {
        let original = self.text.len();
        if folded.map_or_else(
            || title.bytes().any(|b| b.is_ascii_uppercase()),
            |s| s != title,
        ) {
            self.text.push_str(title);
        }
        let search = self.text.len();
        let text = folded.unwrap_or(title);
        self.text.push_str(text);
        if folded.is_none() {
            self.text[search..].make_ascii_lowercase();
        }
        self.text.push_str(suffix);
        self.messages.push(Entry {
            id,
            at_ms,
            original: original.try_into().unwrap(),
            search: search.try_into().unwrap(),
            title_len: text.len().try_into().unwrap(),
            end: self.text.len().try_into().unwrap(),
        });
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
            let start = row.search as usize;
            let full = &self.text[start..row.end as usize];
            let folded = &full[..row.title_len as usize];
            let Some(score) = rank(folded, full, query) else {
                continue;
            };
            total += 1;
            let hit = Hit {
                score,
                position,
                at_ms: row.at_ms,
                title: if row.original == row.search {
                    folded
                } else {
                    &self.text[row.original as usize..start]
                },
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

fn rank(title: &str, full: &str, q: &Query<'_>) -> Option<u8> {
    if q.folded.is_empty() {
        Some(0)
    } else if title == q.folded {
        Some(4)
    } else if title.starts_with(q.folded) {
        Some(3)
    } else if title.contains(q.folded) {
        Some(2)
    } else if q.terms.iter().all(|term| full.contains(term)) {
        Some(1)
    } else {
        None
    }
}

// Smaller is better, so the heap exposes the last retained result.
// All candidates are messages, so there is no kind tie-break.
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
