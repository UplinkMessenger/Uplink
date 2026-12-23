//! Decode immutable pages without retaining the conversation or its text.
//! The on-disk representation and the caller's compressed pages never change.

use std::borrow::Cow;
use std::io::Write;

use flate2::{Decompress, FlushDecompress, Status};
use serde::Deserialize;

const PAGE_ROWS: usize = 512; // A 256-row page can grow before it is split.
const MAX_BYTES: usize = 8 << 20;
const TAIL_BATCH: usize = 4096;

// The exact schema written by ChatRow.toJson. Borrow unescaped strings from
// the decompressed page instead of allocating a String for every field.
#[derive(Deserialize)]
struct Row<'a> {
    i: i64,
    t: i64,
    o: bool,
    #[serde(borrow)]
    b: Cow<'a, str>,
    #[serde(borrow)]
    s: Cow<'a, str>,
    n: Option<Cow<'a, str>>,
    m: Option<Cow<'a, str>>,
    k: Option<i64>,
}

fn page_bytes(input: &[u8], inflated: usize) -> Option<Cow<'_, [u8]>> {
    if input.is_empty() || input.len() > MAX_BYTES || inflated > MAX_BYTES {
        return None;
    }
    if inflated == 0 {
        return Some(Cow::Borrowed(input));
    }
    let mut z = Decompress::new(true);
    // Leave room to consume the end marker. Reject length mismatches,
    // truncated data and trailing bytes instead of accepting partial history.
    let mut bytes = vec![0; inflated + 1];
    if z.decompress(input, &mut bytes, FlushDecompress::Finish)
        .ok()?
        != Status::StreamEnd
        || z.total_in() != input.len() as u64
        || z.total_out() != inflated as u64
    {
        return None;
    }
    bytes.truncate(inflated);
    Some(Cow::Owned(bytes))
}

fn write_text(out: &mut &mut [u8], text: &str) -> Option<()> {
    out.write_all(&(text.len() as u32).to_le_bytes()).ok()?;
    out.write_all(text.as_bytes()).ok()
}

// Wire result is the total before limiting, followed by the newest matching
// rows, in encounter order. The optional fields follow the flags.
fn decode(
    input: &[u8],
    inflated: usize,
    count: usize,
    after: Option<i64>,
    take: usize,
    mut out: &mut [u8],
) -> Option<usize> {
    if !(1..=PAGE_ROWS).contains(&count) || take > count {
        return None;
    }
    let bytes = page_bytes(input, inflated)?;
    let mut rows: Vec<Row<'_>> = serde_json::from_slice(&bytes).ok()?;
    if rows.len() != count {
        return None;
    }
    if let Some(read) = after {
        rows.retain(|r| !r.o && r.n.is_none() && r.t > read);
    }
    let capacity = out.len();
    out.write_all(&(rows.len() as u32).to_le_bytes()).ok()?;
    for row in &rows[rows.len().saturating_sub(take)..] {
        out.write_all(&row.i.to_le_bytes()).ok()?;
        out.write_all(&row.t.to_le_bytes()).ok()?;
        let flags = u8::from(row.o)
            | u8::from(row.n.is_some()) << 1
            | u8::from(row.m.is_some()) << 2
            | u8::from(row.k.is_some()) << 3;
        out.write_all(&[flags]).ok()?;
        write_text(&mut out, &row.b)?;
        write_text(&mut out, &row.s)?;
        if let Some(notice) = &row.n {
            write_text(&mut out, notice)?;
        }
        if let Some(mid) = &row.m {
            write_text(&mut out, mid)?;
        }
        if let Some(kept) = row.k {
            out.write_all(&kept.to_le_bytes()).ok()?;
        }
    }
    Some(capacity - out.len())
}

// Materialized rows stay in Dart. Only (timestamp, flags) cross the boundary.
// Return positions newest first so each successive batch needs fewer slots.
fn unread(metadata: &[i64], read: i64, slots: &mut [u32]) -> i32 {
    let mut total = 0;
    for (i, pair) in metadata.chunks_exact(2).enumerate().rev() {
        if pair[1] == 0 && pair[0] > read {
            if let Some(slot) = slots.get_mut(total) {
                *slot = i as u32;
            }
            total += 1;
        }
    }
    total as i32
}

#[allow(unsafe_code)]
mod ffi {
    use super::{MAX_BYTES, PAGE_ROWS, TAIL_BATCH, decode, unread};
    use std::{panic::catch_unwind, slice};

    /// # Safety
    /// The caller owns disjoint buffers of len readable and capacity writable
    /// bytes until return. An inflated length of zero selects raw JSON.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_history_v1_page(
        data: *const u8,
        len: usize,
        inflated: usize,
        count: usize,
        filter: u32,
        read: i64,
        take: usize,
        out: *mut u8,
        capacity: usize,
    ) -> usize {
        catch_unwind(|| {
            if data.is_null()
                || out.is_null()
                || len > MAX_BYTES
                || capacity > MAX_BYTES + PAGE_ROWS * 41 + 4
                || filter > 1
            {
                return None;
            }
            // SAFETY: bounded disjoint byte slices borrowed only for this call.
            let input = unsafe { slice::from_raw_parts(data, len) };
            let dst = unsafe { slice::from_raw_parts_mut(out, capacity) };
            decode(
                input,
                inflated,
                count,
                (filter != 0).then_some(read),
                take,
                dst,
            )
        })
        .ok()
        .flatten()
        .unwrap_or(0)
    }

    /// # Safety
    /// Input points to 2 * count aligned i64s and slots points to capacity
    /// aligned u32s. Both remain valid and disjoint throughout the call.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_history_v1_unread(
        data: *const i64,
        count: usize,
        read: i64,
        slots: *mut u32,
        capacity: usize,
    ) -> i32 {
        catch_unwind(|| {
            if data.is_null()
                || !data.is_aligned()
                || slots.is_null()
                || !slots.is_aligned()
                || count > TAIL_BATCH
                || capacity > TAIL_BATCH
            {
                return -1;
            }
            // SAFETY: the caller owns both aligned buffers until we return.
            let metadata = unsafe { slice::from_raw_parts(data, count * 2) };
            let dst = unsafe { slice::from_raw_parts_mut(slots, capacity) };
            unread(metadata, read, dst)
        })
        .unwrap_or(-1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::{Compression, write::ZlibEncoder};

    #[test]
    fn history_uses_encounter_order_and_never_counts_calls_or_our_messages() {
        let raw = br#"[
            {"i":1,"b":"early","t":55,"o":false,"s":"received"},
            {"i":2,"b":"mine","t":35,"o":true,"s":"sent"},
            {"i":3,"b":"call","t":37,"o":false,"s":"received","n":"call"},
            {"i":4,"b":"read","t":30,"o":false,"s":"received"},
            {"i":5,"b":"quote\"","t":32,"o":false,"s":"received","k":7,"m":"m"}
        ]"#;
        let mut out = [0; 500];
        let size = decode(raw, 0, 5, Some(30), 1, &mut out).unwrap();
        assert_eq!(out[..4], 2u32.to_le_bytes());
        assert_eq!(out[4..12], 5i64.to_le_bytes());
        assert_eq!(out[20], 12);
        assert_eq!(out[size - 8..size], 7i64.to_le_bytes());
        assert!(decode(raw, 0, 5, Some(30), 1, &mut out[..size - 1]).is_none());
        assert!(decode(raw, 0, 4, None, 4, &mut out).is_none());
        assert_eq!(decode(raw, 0, 5, Some(30), 0, &mut out), Some(4));
        let mut slots = [0; 1];
        assert_eq!(
            unread(&[55, 0, 35, 1, 37, 2, 30, 0, 32, 0], 30, &mut slots),
            2
        );
        assert_eq!(slots, [4]);
    }

    #[test]
    fn history_checks_compressed_page_boundaries() {
        let raw = br#"[{"i":-9,"b":"hi","t":42,"o":true,"s":"sent"}]"#;
        let mut z = ZlibEncoder::new(Vec::new(), Compression::fast());
        z.write_all(raw).unwrap();
        let mut bytes = z.finish().unwrap();
        let mut out = [0; 90];
        assert!(decode(&bytes, raw.len(), 1, None, 1, &mut out).is_some());
        assert!(page_bytes(&bytes, raw.len() - 1).is_none());
        assert!(page_bytes(&bytes, raw.len() + 1).is_none());
        assert!(page_bytes(&bytes[..bytes.len() - 1], raw.len()).is_none());
        bytes.push(0);
        assert!(page_bytes(&bytes, raw.len()).is_none());
        assert!(page_bytes(&bytes, MAX_BYTES + 1).is_none());
        assert!(decode(b"[]", 0, 1, None, 1, &mut out).is_none());
    }
}
