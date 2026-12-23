//! Restore the current standalone record without instantiating old messages
//! in Dart. Accept only the schema produced by the app's writer. A rejected
//! record goes back through the existing streaming loader and migration logic.

use flate2::{Compression, write::ZlibEncoder};
use serde::{Deserialize, Serialize};
use serde_json::value::RawValue;
use std::{borrow::Cow, io::Write};

const PAGE: usize = 256;
const TAIL: usize = 16;
const PACK_ABOVE: usize = 64;
const MAX_FILE: usize = 32 << 20;

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Record<'a> {
    #[serde(borrow)]
    prefs: &'a RawValue,
    buddies: &'a RawValue,
    #[serde(skip_serializing_if = "Option::is_none")]
    rev: Option<&'a RawValue>,
    next: i64,
    threads: Vec<Thread<'a>>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Thread<'a> {
    id: i64,
    a: String,
    m: i64,
    u: bool,
    ra: i64,
    ar: bool,
    p: bool,
    mu: bool,
    d: Option<String>,
    #[serde(borrow)]
    rows: Vec<&'a RawValue>,
    #[serde(skip_deserializing)]
    pages: Vec<Page>,
    #[serde(skip_deserializing)]
    max_kept: i64,
}

// Keep field order and omitted nulls identical to ChatRow.toJson.
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Row<'a> {
    i: i64,
    #[serde(borrow)]
    b: Cow<'a, str>,
    t: i64,
    o: bool,
    #[serde(borrow)]
    s: Cow<'a, str>,
    #[serde(skip_serializing_if = "Option::is_none")]
    n: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    m: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    k: Option<i64>,
}

#[derive(Serialize)]
struct Page {
    count: usize,
    raw: usize,
    size: usize,
    bloom: bool,
    min_id: i64,
    max_id: i64,
    min_at: i64,
    max_at: i64,
    newest_in: i64,
    incoming: usize,
    min_kept: i64,
    max_kept: i64,
    handed: usize,
}

// Match the UTF-16 hashes in history_codec.dart, including non-BMP ids.
fn add_mid(bits: &mut [u8; 256], mid: &str) {
    let mut h1 = 0x811c9dc5u32;
    let mut h2 = 0x01000193u32;
    for (i, unit) in mid.encode_utf16().enumerate() {
        h1 = (h1 ^ u32::from(unit)).wrapping_mul(16777619) & 0x7fffffff;
        h2 = h2.wrapping_mul(31).wrapping_add(u32::from(unit) + i as u32) & 0x7fffffff;
    }
    if h2 == 0 {
        h2 = 0x27d4eb2d;
    }
    for k in 0..4 {
        let bit = (h1.wrapping_add(h2.wrapping_mul(k)) & 2047) as usize;
        bits[bit >> 3] |= 1 << (bit & 7);
    }
}

fn page(out: &mut &mut [u8], input: &[&RawValue], max_kept: &mut i64) -> Option<Page> {
    let rows = input
        .iter()
        .map(|raw| serde_json::from_str::<Row>(raw.get()))
        .collect::<Result<Vec<_>, _>>()
        .ok()?;
    let raw = serde_json::to_vec(&rows).ok()?;
    let mut z = ZlibEncoder::new(Vec::new(), Compression::fast());
    z.write_all(&raw).ok()?;
    let compressed = z.finish().ok()?;
    let bytes = if raw.len() >= 256 && compressed.len() + 64 < raw.len() {
        &compressed
    } else {
        &raw
    };
    let first = rows.first()?;
    let mut summary = Page {
        count: rows.len(),
        raw: raw.len(),
        size: bytes.len(),
        bloom: false,
        min_id: first.i,
        max_id: first.i,
        min_at: first.t,
        max_at: first.t,
        newest_in: 0,
        incoming: 0,
        min_kept: 0,
        max_kept: 0,
        handed: 0,
    };
    let mut bits = [0u8; 256];
    for r in &rows {
        summary.min_id = summary.min_id.min(r.i);
        summary.max_id = summary.max_id.max(r.i);
        summary.min_at = summary.min_at.min(r.t);
        summary.max_at = summary.max_at.max(r.t);
        if !r.o {
            summary.newest_in = summary.newest_in.max(r.t);
            summary.incoming += usize::from(r.n.is_none());
        }
        if let Some(mid) = &r.m {
            summary.bloom = true;
            add_mid(&mut bits, mid);
        }
        *max_kept = (*max_kept).max(r.k.unwrap_or(0));
        if r.n.is_none() && r.s != "failed" && r.s != "sending" && !r.b.is_empty() {
            let at = r.k.unwrap_or(r.t);
            if summary.handed == 0 {
                summary.min_kept = at;
                summary.max_kept = at;
            }
            summary.min_kept = summary.min_kept.min(at);
            summary.max_kept = summary.max_kept.max(at);
            summary.handed += 1;
        }
    }
    out.write_all(bytes).ok()?;
    if summary.bloom {
        out.write_all(&bits).ok()?;
    }
    Some(summary)
}

// Each page's bytes and optional Bloom filter are followed by one JSON
// directory containing the original headers, page metadata and live tails.
// Its little-endian byte length occupies the final four bytes.
fn pack(input: &[u8], mut out: &mut [u8]) -> Option<usize> {
    let mut archive: Record = serde_json::from_slice(input).ok()?;
    let capacity = out.len();
    for thread in &mut archive.threads {
        if thread.rows.len() <= PACK_ABOVE {
            continue;
        }
        let tail = thread.rows.len() - TAIL;
        for chunk in thread.rows[..tail].chunks(PAGE) {
            thread
                .pages
                .push(page(&mut out, chunk, &mut thread.max_kept)?);
        }
        thread.rows.drain(..tail);
    }
    let start = out.len();
    serde_json::to_writer(&mut out, &archive).ok()?;
    let len = (start - out.len()) as u32;
    out.write_all(&len.to_le_bytes()).ok()?;
    Some(capacity - out.len())
}

#[allow(unsafe_code)]
mod ffi {
    use super::{MAX_FILE, pack};
    /// # Safety
    /// Caller provides separate input and output buffers of len bytes,
    /// both valid until return. Zero requests the original decoder.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_restore_v1(
        input: *const u8,
        len: usize,
        output: *mut u8,
    ) -> usize {
        if len == 0 || len > MAX_FILE || input.is_null() || output.is_null() {
            return 0;
        }
        std::panic::catch_unwind(|| {
            // SAFETY: pointers and length checked above, ownership kept by caller.
            let data = unsafe { std::slice::from_raw_parts(input, len) };
            let out = unsafe { std::slice::from_raw_parts_mut(output, len) };
            pack(data, out)
        })
        .ok()
        .flatten()
        .unwrap_or(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn malformed_legacy_and_future_records_request_recovery() {
        for data in [
            br#"{"history":1}"#.as_slice(),
            br#"{"next":1,"prefs":{},"buddies":"[]","threads":[],"other":1}"#,
            br#"{"next":1,"prefs":{},"buddies":"[]","threads":[}"#,
        ] {
            assert!(pack(data, &mut [0; 1024]).is_none());
        }
        let valid = br#"{"next":1,"prefs":{},"buddies":"[]","threads":[]}"#;
        assert!(pack(valid, &mut [0; 4]).is_none());
    }
}
