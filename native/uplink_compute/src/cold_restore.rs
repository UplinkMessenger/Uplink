//! Restore the current standalone record without instantiating old messages
//! in Dart. Accept only the schema produced by the app's writer. A rejected
//! record goes back through the existing streaming loader and migration logic.

use flate2::{Compression, write::ZlibEncoder};
use memchr::memmem::{self, Finder};
use serde::{
    Deserialize, Deserializer, Serialize,
    de::{Error, MapAccess, SeqAccess, Visitor, value::MapAccessDeserializer},
};
use serde_json::value::RawValue;
use std::{borrow::Cow, io::Write, marker::PhantomData};

const PAGE: usize = 256;
const TAIL: usize = 16;
const PACK_ABOVE: usize = 64;
const MAX_FILE: usize = 32 << 20;

// Serde's derived struct decoder also accepts arrays of positional fields.
// Require objects as the Dart reader does, including for the live tail.
#[derive(Serialize)]
#[serde(transparent)]
struct Object<T>(T);

impl<'de, T: Deserialize<'de>> Deserialize<'de> for Object<T> {
    fn deserialize<D: Deserializer<'de>>(input: D) -> Result<Self, D::Error> {
        struct OnlyMap<T>(PhantomData<T>);

        impl<'de, T: Deserialize<'de>> Visitor<'de> for OnlyMap<T> {
            type Value = T;
            fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
                f.write_str("a JSON object")
            }
            fn visit_map<M: MapAccess<'de>>(self, map: M) -> Result<T, M::Error> {
                T::deserialize(MapAccessDeserializer::new(map))
            }
        }
        input.deserialize_map(OnlyMap(PhantomData)).map(Self)
    }
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Record {
    prefs: Box<RawValue>,
    buddies: Box<RawValue>,
    #[serde(skip_serializing_if = "Option::is_none")]
    rev: Option<Box<RawValue>>,
    next: i64,
    threads: Vec<Object<Thread>>,
}

#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Thread {
    id: i64,
    a: String,
    m: i64,
    u: bool,
    ra: i64,
    ar: bool,
    p: bool,
    mu: bool,
    d: Option<String>,
    #[serde(deserialize_with = "read_rows")]
    rows: PackedRows,
}

// Own only the encoded live tail and the finished pages once a thread is read.
// Borrowed row fields never outlive the current page plus its lookahead.
#[derive(Serialize)]
struct PackedRows {
    tail: Box<RawValue>,
    pages: Vec<Page>,
    max_kept: i64,
}

struct RowsVisitor;

impl<'de> Visitor<'de> for RowsVisitor {
    type Value = PackedRows;

    fn expecting(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result {
        f.write_str("a thread's message array")
    }

    fn visit_seq<S: SeqAccess<'de>>(self, mut input: S) -> Result<PackedRows, S::Error> {
        let mut rows = Vec::new();
        let mut pages = Vec::new();
        let mut max_kept = 0;
        while let Some(Object(row)) = input.next_element::<Object<Row>>()? {
            rows.push(row);
            // Only commit a full page when there are enough newer rows to
            // leave the same live tail as Dart's packRowsIfLarge.
            if rows.len() == PAGE + TAIL {
                pages.push(
                    page(&rows[..PAGE], &mut max_kept)
                        .ok_or_else(|| S::Error::custom("bad history page"))?,
                );
                rows.drain(..PAGE);
            }
        }
        if (!pages.is_empty() || rows.len() > PACK_ABOVE) && rows.len() > TAIL {
            let n = rows.len() - TAIL;
            pages.push(
                page(&rows[..n], &mut max_kept)
                    .ok_or_else(|| S::Error::custom("bad final page"))?,
            );
            rows.drain(..n);
        }
        let tail = serde_json::value::to_raw_value(&rows).map_err(S::Error::custom)?;
        Ok(PackedRows {
            tail,
            pages,
            max_kept,
        })
    }
}

fn read_rows<'de, D: Deserializer<'de>>(input: D) -> Result<PackedRows, D::Error> {
    input.deserialize_seq(RowsVisitor)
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
    #[serde(skip)]
    payload: Box<[u8]>,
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

fn page(rows: &[Row], max_kept: &mut i64) -> Option<Page> {
    let raw = serde_json::to_vec(rows).ok()?;
    let raw_len = raw.len();
    let mut bytes = if raw_len >= 256 {
        let mut z = ZlibEncoder::new(Vec::new(), Compression::fast());
        z.write_all(&raw).ok()?;
        let compressed = z.finish().ok()?;
        if compressed.len() + 64 < raw_len {
            compressed
        } else {
            raw
        }
    } else {
        raw
    };
    let first = rows.first()?;
    let mut summary = Page {
        count: rows.len(),
        raw: raw_len,
        payload: Box::default(),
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
    for r in rows {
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
    if summary.bloom {
        bytes.extend_from_slice(&bits);
    }
    summary.payload = bytes.into_boxed_slice();
    Some(summary)
}

// Rows of a long chat are packed here and never read in Dart, which is several
// times quicker than Dart. Rows of a short one are read here and then by Dart
// all the same, about a quarter as much again. So a record is worth it when
// enough of its rows are in long chats. An account of short ones once took both
// readers in turn. Neither word looked for can be in what someone wrote, where
// a quote has a backslash before it.
fn worth_packing(record: &[u8]) -> bool {
    const PLENTY: usize = 2048;
    let row = Finder::new(b"{\"i\":");
    let mut chats = memmem::find_iter(record, b"\"rows\":[").peekable();
    let (mut packed, mut loose) = (0, 0);
    while let Some(start) = chats.next() {
        let end = chats.peek().copied().unwrap_or(record.len());
        let rows = row
            .find_iter(&record[start..end])
            .take(PLENTY + TAIL)
            .count();
        if rows > PACK_ABOVE {
            packed += rows - TAIL;
            loose += TAIL;
        } else {
            loose += rows;
        }
        if packed >= PLENTY && packed * 4 >= loose {
            return true;
        }
    }
    packed > 0 && packed * 4 >= loose
}

// Each page's bytes and optional Bloom filter are followed by one JSON
// directory containing the original headers, page metadata and live tails.
// Its little-endian byte length occupies the final four bytes.
fn pack(buffer: &mut [u8]) -> Option<usize> {
    // No borrowed input survives deserialization. Write into the caller's
    // original scratch space, never the file. Free each page after copying.
    let Object(mut archive): Object<Record> = serde_json::from_slice(buffer).ok()?;
    let capacity = buffer.len();
    let mut out = buffer;
    for Object(thread) in &mut archive.threads {
        for page in &mut thread.rows.pages {
            out.write_all(&std::mem::take(&mut page.payload)).ok()?;
        }
    }
    let start = out.len();
    serde_json::to_writer(&mut out, &archive).ok()?;
    let len = (start - out.len()) as u32;
    out.write_all(&len.to_le_bytes()).ok()?;
    Some(capacity - out.len())
}

#[allow(unsafe_code)]
mod ffi {
    use super::{MAX_FILE, pack, worth_packing};
    /// # Safety
    /// Caller grants exclusive access to `len` initialized bytes through
    /// return. The scratch buffer is consumed even when packing fails.
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn uplink_restore_v2(buffer: *mut u8, len: usize) -> usize {
        if len == 0 || len > MAX_FILE || buffer.is_null() {
            return 0;
        }
        std::panic::catch_unwind(|| {
            // SAFETY: pointer and length checked above, ownership kept by caller.
            let record = unsafe { std::slice::from_raw_parts_mut(buffer, len) };
            worth_packing(record).then(|| pack(record)).flatten()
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
    fn page_lookahead_keeps_only_explicit_cold_kept_times() {
        let mut buffer = serde_json::to_vec(&serde_json::json!({
            "next":530,"prefs":{},"buddies":"[]",
            "threads":[{"id":1,"a":"@desk","m":0,"u":false,"ra":0,"ar":false,
                "p":false,"mu":false,"d":null,
                "rows":(1..=529).map(|i|serde_json::json!({
                    "i":i, "b":"voice 👋","t":i,"o":false,"s":"received","k":i
                })).collect::<Vec<_>>()
            }]
        }))
        .unwrap();
        let n = pack(&mut buffer).unwrap();
        let len = u32::from_le_bytes(buffer[n - 4..n].try_into().unwrap()) as usize;
        let directory: serde_json::Value =
            serde_json::from_slice(&buffer[n - 4 - len..n - 4]).unwrap();
        let rows = &directory["threads"][0]["rows"];
        assert_eq!(rows["max_kept"], 513);
        assert_eq!(rows["tail"][0]["i"], 514);
        assert_eq!(rows["tail"][15]["i"], 529);
        let pages = rows["pages"].as_array().unwrap();
        assert_eq!(pages.len(), 3);
        assert_eq!(pages[0]["count"], 256);
        assert_eq!(pages[1]["count"], 256);
        assert_eq!(pages[2]["count"], 1);
        assert_eq!(pages[2]["size"], pages[2]["raw"]);
    }

    #[test]
    fn only_a_record_with_enough_in_long_chats_is_packed() {
        let record = |chats: &[usize], said: &str| {
            let threads: Vec<_> = chats
                .iter()
                .map(|&rows| {
                    let rows: Vec<_> = (0..rows)
                        .map(|i| serde_json::json!({"i":i,"b":said,"t":i,"o":false,"s":""}))
                        .collect();
                    serde_json::json!({"id":1,"a":"@desk","rows":rows})
                })
                .collect();
            // As the app writes it: serde_json here would sort the names.
            serde_json::to_string(&serde_json::json!({"threads":threads}))
                .unwrap()
                .replace("{\"b\":", "{\"i\":0,\"b\":")
        };
        for (chats, worth) in [
            (vec![], false),
            (vec![0, 1, 64], false),
            (vec![65], true),
            (vec![50; 200], false),
            (vec![100; 5], true),
            // 84 packed of 5,100, then 984 of 6,000.
            ([vec![100], vec![50; 100]].concat(), false),
            ([vec![50; 60], vec![1000]].concat(), true),
            (vec![5000], true),
        ] {
            let text = record(&chats, "hello");
            assert_eq!(worth_packing(text.as_bytes()), worth, "{chats:?}");
            // Someone writing about the record itself changes nothing.
            let sly = record(&chats, r#"{"i":1},"rows":[{"i":2},{"i":3}]"#);
            assert_eq!(worth_packing(sly.as_bytes()), worth, "{chats:?}");
        }
    }

    #[test]
    fn malformed_legacy_and_future_records_request_recovery() {
        for data in [
            br#"{"history":1}"#.as_slice(),
            br#"{"next":1,"prefs":{},"buddies":"[]","threads":[],"other":1}"#,
            br#"{"next":1,"prefs":{},"buddies":"[]","threads":[}"#,
        ] {
            assert!(pack(&mut data.to_vec()).is_none());
        }
        let valid = br#"{"next":1,"prefs":{},"buddies":"[]","threads":[]}"#;
        assert!(pack(&mut valid.to_vec()).is_none());
    }
}
