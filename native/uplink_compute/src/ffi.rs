//! v2 uses caller-owned buffers. No Dart pointer is retained after a call.
//! Opaque numbers (never native addresses) make late cancellation and repeated
//! disposal harmless. The registry mutex is released before scanning or dropping.
use crate::{Index, LIMIT, Query, SnapshotId};
use std::collections::HashMap;
use std::panic::catch_unwind;
use std::sync::{
    Arc, LazyLock, Mutex,
    atomic::{AtomicU64, Ordering::Relaxed},
};

const MAX_BYTES: usize = 96 << 20;
const MAX_BATCH: usize = 4 << 20;
const MAX_QUERY: usize = 64 << 10;
const MAX_ROWS: usize = 250_000;
struct Handle {
    index: Mutex<Index>,
    count: usize,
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

#[unsafe(no_mangle)]
pub extern "C" fn uplink_search_v2_create(epoch: u64, revision: u64, count: usize) -> u64 {
    catch_unwind(|| {
        if count > MAX_ROWS {
            return None;
        }
        let snapshot = SnapshotId {
            profile_epoch: epoch,
            revision,
        };
        let handle = Arc::new(Handle {
            index: Mutex::new(Index::with_capacity(snapshot, count)),
            count,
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

// Batches arrive in slot order. Reject a partial batch atomically, and
// never answer queries against a partially transferred revision.
fn append(index: &mut Index, total: usize, data: &[u8]) -> Option<()> {
    let mut r = Reader(data);
    let first = r.number()?;
    if first != index.messages.len() || r.0.is_empty() {
        return None;
    }
    while !r.0.is_empty() {
        let slot = index.messages.len();
        if slot >= total {
            return None;
        }
        let (date, tail) = r.0.split_at_checked(8)?;
        r.0 = tail;
        let title = r.text()?;
        let folded = if title.is_ascii() {
            None
        } else {
            Some(r.text()?)
        };
        let suffix = r.text()?;
        if !suffix.starts_with('\n')
            || index.text.len() + title.len() + folded.unwrap_or(title).len() + suffix.len()
                > MAX_BYTES
        {
            return None;
        }
        index.push(
            slot as u64,
            i64::from_le_bytes(date.try_into().ok()?),
            title,
            folded,
            suffix,
        );
    }
    Some(())
}

/// # Safety
/// data must be readable for len bytes until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_search_v2_append(key: u64, data: *const u8, len: usize) -> u32 {
    catch_unwind(|| {
        if data.is_null() || len > MAX_BATCH {
            return None;
        }
        let handle = lookup(key)?;
        let mut index = handle.index.try_lock().ok()?;
        let old = (index.messages.len(), index.text.len());
        // SAFETY: the caller owns this packet through the end of the call.
        let bytes = unsafe { std::slice::from_raw_parts(data, len) };
        if append(&mut index, handle.count, bytes).is_none() {
            index.messages.truncate(old.0);
            index.text.truncate(old.1);
            return None;
        }
        Some(1)
    })
    .ok()
    .flatten()
    .unwrap_or(0)
}

/// # Safety
/// data must be readable for len bytes and out must point to a separate
/// writable array of capacity aligned u64s until this call returns.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_search_v2_find(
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
        let index = handle.index.try_lock().ok()?;
        if index.messages.len() != handle.count {
            return None;
        }
        let found = index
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
pub extern "C" fn uplink_search_v2_cancel(key: u64, request: u64) {
    let _ = catch_unwind(|| {
        if let Some(handle) = lookup(key) {
            handle.cancelled_through.fetch_max(request, Relaxed);
        }
    });
}

#[unsafe(no_mangle)]
pub extern "C" fn uplink_search_v2_drop(key: u64) {
    let _ = catch_unwind(|| {
        let retired = INDEXES.lock().ok().and_then(|mut map| map.remove(&key));
        drop(retired);
    });
}

/// Dynamic palette operations. Lengths are in u32 words, including any
/// padding for UTF-16. No pointers are retained. -1 denotes a rejected packet.
///
/// # Safety
/// The caller owns disjoint aligned input and output arrays for this call,
/// readable for len u32s and writable for capacity u32s respectively.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn uplink_search_v2_palette(
    op: u32,
    data: *const u32,
    len: usize,
    out: *mut u32,
    capacity: usize,
) -> i32 {
    catch_unwind(|| {
        if data.is_null()
            || out.is_null()
            || !data.is_aligned()
            || !out.is_aligned()
            || len > MAX_BYTES / 4
            || capacity > MAX_BYTES / 4
        {
            return None;
        }
        // SAFETY: bounded aligned arrays owned by the caller for the duration of this call.
        let result = unsafe { std::slice::from_raw_parts_mut(out, capacity) };
        let n = if op == 0 {
            // SAFETY: the first word is the used length in u16 units. Exclude padding.
            let units = unsafe { std::slice::from_raw_parts(data.cast::<u16>(), len * 2) };
            let used = *units.first()? as usize | ((*units.get(1)? as usize) << 16);
            crate::palette::select(units.get(2..)?.get(..used)?, result)?
        } else {
            // SAFETY: data and result are disjoint arrays from the caller.
            let input = unsafe { std::slice::from_raw_parts(data, len) };
            match op {
                1 => crate::palette::facets(input, result)?,
                2 => crate::palette::counts(input, result)?,
                _ => return None,
            }
        };
        i32::try_from(n).ok()
    })
    .ok()
    .flatten()
    .unwrap_or(-1)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn text(bytes: &mut Vec<u8>, value: &str) {
        bytes.extend((value.len() as u32).to_le_bytes());
        bytes.extend(value.as_bytes());
    }
    #[test]
    fn append_reuses_unchanged_titles_and_rolls_back_partial_batches() {
        let key = uplink_search_v2_create(1, 2, 2);
        let handle = lookup(key).unwrap();
        let load = |data: &[u8]| unsafe { uplink_search_v2_append(key, data.as_ptr(), data.len()) };
        let mut first = 0u32.to_le_bytes().to_vec();
        first.extend(42i64.to_le_bytes());
        text(&mut first, "boarding");
        text(&mut first, "\nharbor");
        let mut next = 1u32.to_le_bytes().to_vec();
        next.extend(43i64.to_le_bytes());
        text(&mut next, "BÉTA");
        text(&mut next, "béta");
        text(&mut next, "\nsea");
        assert_eq!(load(&next), 0);
        assert_eq!(load(&first), 1);
        next.push(0);
        assert_eq!(load(&next), 0);
        assert_eq!(handle.index.lock().unwrap().text, "boarding\nharbor");
        next.pop();
        assert_eq!(load(&next), 1);
        let index = handle.index.lock().unwrap();
        assert_eq!(index.messages.len(), 2);
        assert_eq!(index.text, "boarding\nharborBÉTAbéta\nsea");
        uplink_search_v2_drop(key);
    }

    #[test]
    fn bounded_decode_and_lifetime() {
        let mut rows = 0u32.to_le_bytes().to_vec();
        rows.extend((-123i64).to_le_bytes());
        text(&mut rows, "A");
        text(&mut rows, "\nfoo");
        assert_eq!(uplink_search_v2_create(1, 2, MAX_ROWS + 1), 0);
        let key = uplink_search_v2_create(1, 2, 1);
        assert_ne!(key, 0);
        let load = |data: &[u8]| unsafe { uplink_search_v2_append(key, data.as_ptr(), data.len()) };
        for i in 0..rows.len() {
            assert_eq!(load(&rows[..i]), 0);
        }
        rows.push(0);
        assert_eq!(load(&rows), 0);
        rows.pop();
        let mut invalid = rows.clone();
        *invalid.last_mut().unwrap() = 0xff;
        assert_eq!(load(&invalid), 0);
        let mut query = vec![];
        text(&mut query, "a");
        text(&mut query, "a");
        let mut answer = [0; LIMIT + 4];
        let mut find = |id, rev, bytes: &[u8], cap| unsafe {
            uplink_search_v2_find(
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
        assert_eq!(find(1, 2, &query, 64), 0);
        assert_eq!(load(&rows), 1);
        assert_eq!(load(&rows), 0);
        assert_eq!(find(1, 3, &query, 64), 0);
        assert_eq!(find(1, 2, &query, 63), 0);
        assert_eq!(find(1, 2, &query[..9], 64), 0);
        std::thread::spawn(move || uplink_search_v2_cancel(key, 2))
            .join()
            .unwrap();
        assert_eq!(find(2, 2, &query, 64), 0);
        assert_eq!(find(3, 2, &query, 64), 5);
        uplink_search_v2_drop(key);
        uplink_search_v2_drop(key);
        uplink_search_v2_cancel(key, 3);
        assert_eq!(find(4, 2, &query, 64), 0);
        assert_eq!(answer[..5], [1, 2, 3, 1, 0]);
    }
}
