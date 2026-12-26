//! A person's messages as this device keeps them: the packed pages of a long chat read, and the whole record opened
//! when the app starts. What a page and the record are is lib/standalone/history_codec.dart's to say, until writing
//! them is done here too.
mod restore;

use crate::{calls, wire};
use flate2::{Decompress, FlushDecompress, Status};
use serde::Deserialize;
use std::borrow::Cow;

pub use restore::CALLS as RESTORE;

wire! {
    /// The newest rows asked for of a page, oldest first, and how many there were to choose from.
    pub struct HistoryPage {
        pub total: u32,
        pub rows: Vec<HistoryRow>,
    }
    /// One message, as ChatRow has it.
    pub struct HistoryRow {
        pub id: i64,
        pub at: i64,
        pub out: bool,
        pub body: String,
        pub state: String,
        pub notice: Option<String>,
        pub mid: Option<String>,
        pub kept: Option<i64>,
    }
}

calls! {
    now {
        /// The order that puts `times` oldest first, those of one moment staying as they were.
        pub fn oldest_first(times: Vec<i64>) -> Vec<u32> {
            let mut order: Vec<u32> = (0..times.len() as u32).collect();
            order.sort_unstable_by_key(|&i| (times[i as usize], i));
            order
        }

        /// Reads a page of messages (JSON, deflated from `inflated` bytes, or plain where that is 0) and gives the
        /// newest `take`. After `read`, only what others have said since then is counted and given.
        pub fn history_page(page: &[u8], inflated: u32, take: u32, read: Option<i64>) -> HistoryPage {
            let json = unpacked(page, inflated as usize).expect("a page as the app packs it");
            let mut rows: Vec<Row> = serde_json::from_slice(&json).expect("rows as the app writes them");
            if let Some(read) = read {
                rows.retain(|row| !row.o && row.n.is_none() && row.t > read);
            }
            let total = rows.len();
            let rows = rows.drain(total.saturating_sub(take as usize)..).map(HistoryRow::from).collect();
            HistoryPage { total: total as u32, rows }
        }
    }
}

/// What ChatRow.toJson writes, its texts left where they are in the page.
#[derive(Deserialize)]
struct Row<'a> {
    i: i64,
    t: i64,
    o: bool,
    #[serde(borrow)]
    b: Cow<'a, str>,
    #[serde(borrow)]
    s: Cow<'a, str>,
    #[serde(borrow)]
    n: Option<Cow<'a, str>>,
    #[serde(borrow)]
    m: Option<Cow<'a, str>>,
    k: Option<i64>,
}

impl From<Row<'_>> for HistoryRow {
    fn from(row: Row<'_>) -> Self {
        Self {
            id: row.i,
            at: row.t,
            out: row.o,
            body: row.b.into(),
            state: row.s.into(),
            notice: row.n.map(Into::into),
            mid: row.m.map(Into::into),
            kept: row.k,
        }
    }
}

/// A page's JSON. A length that isn't so, a page cut short or bytes left over are none, rather than part of a chat.
fn unpacked(page: &[u8], inflated: usize) -> Option<Cow<'_, [u8]>> {
    if inflated == 0 {
        return Some(page.into());
    }
    // One byte of room more than it takes, for the end of the stream to be read too.
    let mut json = vec![0; inflated + 1];
    let mut zlib = Decompress::new(true);
    let ended = zlib.decompress(page, &mut json, FlushDecompress::Finish).ok()? == Status::StreamEnd;
    if !ended || zlib.total_in() != page.len() as u64 || zlib.total_out() != inflated as u64 {
        return None;
    }
    json.truncate(inflated);
    Some(json.into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::Compression;
    use flate2::write::ZlibEncoder;
    use std::io::Write;

    #[test]
    fn one_moment_keeps_its_order() {
        assert_eq!(oldest_first(vec![7, i64::MAX, 7, i64::MIN, -1, 7]), [3, 4, 0, 2, 5, 1]);
    }

    #[test]
    fn what_is_new_is_counted_without_calls_and_our_own() {
        let page = br#"[
            {"i":1,"b":"early","t":55,"o":false,"s":"received"},
            {"i":2,"b":"mine","t":35,"o":true,"s":"sent"},
            {"i":3,"b":"call","t":37,"o":false,"s":"received","n":"call"},
            {"i":4,"b":"read","t":30,"o":false,"s":"received"},
            {"i":5,"b":"quote\"","t":32,"o":false,"s":"received","k":7,"m":"m"}
        ]"#;
        let found = history_page(page, 0, 1, Some(30));
        assert_eq!((found.total, found.rows.len()), (2, 1));
        let row = &found.rows[0];
        assert_eq!((row.id, row.body.as_str(), row.kept, row.mid.as_deref()), (5, "quote\"", Some(7), Some("m")));
        assert_eq!(history_page(page, 0, 9, None).rows.len(), 5);
        assert_eq!(history_page(page, 0, 0, Some(30)), HistoryPage { total: 2, rows: vec![] });
    }

    #[test]
    fn a_page_is_read_whole_or_not_at_all() {
        let raw = br#"[{"i":-9,"b":"hi","t":42,"o":true,"s":"sent"}]"#;
        let mut zlib = ZlibEncoder::new(Vec::new(), Compression::fast());
        zlib.write_all(raw).unwrap();
        let mut page = zlib.finish().unwrap();
        assert_eq!(unpacked(&page, raw.len()).unwrap(), raw.as_slice());
        assert!(unpacked(&page, raw.len() - 1).is_none());
        assert!(unpacked(&page, raw.len() + 1).is_none());
        assert!(unpacked(&page[..page.len() - 1], raw.len()).is_none());
        page.push(0);
        assert!(unpacked(&page, raw.len()).is_none());
    }
}
