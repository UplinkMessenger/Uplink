//! v1 uses caller-owned buffers. No Dart pointer is retained after a call.
//! Opaque numbers (never native addresses) make late cancellation and repeated
//! disposal harmless. Locks protect only the registry, never a scan or a drop.
use crate::{Index, LIMIT, Message, Query, SnapshotId};
use std::collections::HashMap;
use std::panic::catch_unwind;
use std::sync::{
    Arc, LazyLock, Mutex,
    atomic::{AtomicU64, Ordering::Relaxed},
};

const MAX_BYTES: usize = 96 << 20;
const MAX_QUERY: usize = 64 << 10;
const MAX_ROWS: usize = 250_000;
struct Handle {
    index: Index,
    cancelled_through: AtomicU64,
}
static NEXT: AtomicU64 = AtomicU64::new(1);
static INDEXES: LazyLock<Mutex<HashMap<u64, Arc<Handle>>>> = LazyLock::new(Default::default);

fn lookup(key: u64) -> Option<Arc<Handle>> {
    INDEXES.lock().ok()?.get(&key).cloned()
}

struct Reader<'a>(&'a [u8]);
impl<'a> Reader<'a> {
    fn number(&mut self) -> Option<usize> {
        let (bytes, tail) = self.0.split_at_checked(4)?;
        self.0 = tail;
        Some(u32::from_le_bytes(bytes.try_into().ok()?) as usize)
    }
    fn text(&mut self) -> Option<&'a str> {
        let n = self.number()?;
        let (bytes, tail) = self.0.split_at_checked(n)?;
        self.0 = tail;
        std::str::from_utf8(bytes).ok()
    }
}

fn decode(snapshot: SnapshotId, data: &[u8]) -> Option<Index> {
    let mut r = Reader(data);
    let count = r.number()?;
    if count > MAX_ROWS || count > r.0.len() / 20 {
        return None;
    }
    // The palette has already deduplicated the map. Each ID is the position
    // in this immutable revision, so there is no second map to build.
    let mut messages = Vec::with_capacity(count);
    for id in 0..count {
        let (date, tail) = r.0.split_at_checked(8)?;
        r.0 = tail;
        messages.push(Message {
            id: id as u64,
            at_ms: i64::from_le_bytes(date.try_into().ok()?),
            title: r.text()?.to_owned(),
            folded_title: r.text()?.to_owned(),
            folded_search: r.text()?.to_owned(),
        });
    }
    r.0.is_empty().then_some(Index { snapshot, messages })
}

/// # Safety
/// data must be readable for len bytes until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_search_v1_load(
    epoch: u64,
    revision: u64,
    data: *const u8,
    len: usize,
) -> u64 {
    catch_unwind(|| {
        if data.is_null() || len > MAX_BYTES {
            return None;
        }
        // SAFETY: the Dart arena owns these bytes for this call.
        let bytes = unsafe { std::slice::from_raw_parts(data, len) };
        let index = decode(
            SnapshotId {
                profile_epoch: epoch,
                revision,
            },
            bytes,
        )?;
        let handle = Arc::new(Handle {
            index,
            cancelled_through: AtomicU64::new(0),
        });
        let key = NEXT
            .fetch_update(Relaxed, Relaxed, |n| n.checked_add(1))
            .ok()?;
        INDEXES.lock().ok()?.insert(key, handle);
        Some(key)
    })
    .ok()
    .flatten()
    .unwrap_or(0)
}

/// # Safety
/// data must be readable for len bytes and out must point to a separate
/// writable array of capacity aligned u64s until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_search_v1_find(
    key: u64,
    epoch: u64,
    revision: u64,
    request: u64,
    data: *const u8,
    len: usize,
    out: *mut u64,
    capacity: usize,
) -> usize {
    catch_unwind(|| {
        if data.is_null()
            || len > MAX_QUERY
            || out.is_null()
            || capacity < 4 + LIMIT
            || !out.is_aligned()
        {
            return None;
        }
        let handle = lookup(key)?;
        // SAFETY: the caller keeps the input arena alive until return.
        let mut r = Reader(unsafe { std::slice::from_raw_parts(data, len) });
        let folded = r.text()?;
        let mut terms = Vec::new();
        while !r.0.is_empty() {
            terms.push(r.text()?);
        }
        if !folded.is_empty() && terms.is_empty() {
            return None;
        }
        let q = Query {
            snapshot: SnapshotId {
                profile_epoch: epoch,
                revision,
            },
            request,
            folded,
            terms: &terms,
        };
        let found = handle
            .index
            .scan(&q, || handle.cancelled_through.load(Relaxed) >= request)
            .ok()?;
        let n = 4 + found.ids.len();
        // SAFETY: at most LIMIT ids, bounded by the capacity checked above.
        let words = unsafe { std::slice::from_raw_parts_mut(out, n) };
        words[..4].copy_from_slice(&[
            found.snapshot.profile_epoch,
            found.snapshot.revision,
            found.request,
            found.total as u64,
        ]);
        words[4..].copy_from_slice(&found.ids);
        Some(n)
    })
    .ok()
    .flatten()
    .unwrap_or(0)
}

#[unsafe(no_mangle)]
pub extern "C" fn uplink_search_v1_cancel(key: u64, request: u64) {
    let _ = catch_unwind(|| {
        if let Some(handle) = lookup(key) {
            handle.cancelled_through.fetch_max(request, Relaxed);
        }
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn uplink_search_v1_drop(key: u64) {
    let _ = catch_unwind(|| {
        let retired = INDEXES.lock().ok().and_then(|mut map| map.remove(&key));
        drop(retired);
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    fn text(bytes: &mut Vec<u8>, value: &str) {
        bytes.extend((value.len() as u32).to_le_bytes());
        bytes.extend(value.as_bytes());
    }
    #[test]
    fn bounded_decode_and_lifetime() {
        let mut rows = 1u32.to_le_bytes().to_vec();
        rows.extend((-123i64).to_le_bytes());
        for s in ["A", "a", "a\nfoo"] {
            text(&mut rows, s);
        }
        let load = |data: &[u8]| unsafe { uplink_search_v1_load(1, 2, data.as_ptr(), data.len()) };
        for i in 0..rows.len() {
            assert_eq!(load(&rows[..i]), 0);
        }
        let key = load(&rows);
        assert_ne!(key, 0);
        rows.push(0);
        assert_eq!(load(&rows), 0);
        rows.pop();
        *rows.last_mut().unwrap() = 0xff;
        assert_eq!(load(&rows), 0);
        let mut query = vec![];
        text(&mut query, "a");
        text(&mut query, "a");
        let mut answer = [0; LIMIT + 4];
        let mut find = |id, rev, bytes: &[u8], cap| unsafe {
            uplink_search_v1_find(
                key,
                1,
                rev,
                id,
                bytes.as_ptr(),
                bytes.len(),
                answer.as_mut_ptr(),
                cap,
            )
        };
        assert_eq!(find(1, 3, &query, 64), 0);
        assert_eq!(find(1, 2, &query, 63), 0);
        assert_eq!(find(1, 2, &query[..9], 64), 0);
        std::thread::spawn(move || uplink_search_v1_cancel(key, 2))
            .join()
            .unwrap();
        assert_eq!(find(2, 2, &query, 64), 0);
        assert_eq!(find(3, 2, &query, 64), 5);
        uplink_search_v1_drop(key);
        uplink_search_v1_drop(key);
        uplink_search_v1_cancel(key, 3);
        assert_eq!(find(4, 2, &query, 64), 0);
        assert_eq!(answer[..5], [1, 2, 3, 1, 0]);
    }
}
