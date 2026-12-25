// Message search in Rust against the answers in native/uplink_compute/fixtures/search_v1.json.
// test/ui/command_palette/command_search_v1_test.dart holds the Dart search to the same file, so the two find the same messages.
use std::sync::atomic::AtomicBool;

use serde::Deserialize;
use uplink_compute::{Index, Interrupted, LIMIT, Matches, Message, Query, SnapshotId};

#[derive(Deserialize)]
struct Fixture {
    version: u8,
    limit: usize,
    snapshots: Vec<Case>,
    #[serde(rename = "dartOnly")]
    dart_only: Vec<InvalidText>,
}

#[derive(Deserialize)]
struct InvalidText {
    units: Vec<u16>,
}

#[derive(Deserialize)]
struct Case {
    name: String,
    rows: Vec<Row>,
    queries: Vec<Expected>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Row {
    id: u64,
    at_ms: i64,
    copies: Option<u64>,
    title: String,
    folded_title: String,
    folded_search: String,
}

#[derive(Deserialize)]
struct Expected {
    folded: String,
    terms: Vec<String>,
    ids: Vec<u64>,
    total: usize,
}

const CURRENT: SnapshotId = SnapshotId {
    profile_epoch: 1,
    revision: 5,
};

#[test]
fn agrees_with_the_flutter_palette() {
    let fixture: Fixture =
        serde_json::from_str(include_str!("../fixtures/search_v1.json")).unwrap();
    assert_eq!(fixture.version, 1);
    assert_eq!(fixture.limit, LIMIT);
    for raw in fixture.dart_only {
        assert!(String::from_utf16(&raw.units).is_err());
    }
    for case in fixture.snapshots {
        let index = Index::new(
            CURRENT,
            case.rows.iter().flat_map(|row| {
                (0..row.copies.unwrap_or(1)).map(move |n| Message {
                    id: row.id + n,
                    at_ms: row.at_ms,
                    title: row.title.clone(),
                    folded_title: row.folded_title.clone(),
                    folded_search: row.folded_search.clone(),
                })
            }),
        );
        for (i, expected) in case.queries.into_iter().enumerate() {
            let terms: Vec<_> = expected.terms.iter().map(String::as_str).collect();
            let q = Query {
                snapshot: CURRENT,
                request: i as u64,
                folded: &expected.folded,
                terms: &terms,
            };
            let result = index.find(&q, &AtomicBool::new(false)).unwrap();
            assert_eq!(
                result,
                Matches {
                    snapshot: CURRENT,
                    request: i as u64,
                    ids: expected.ids,
                    total: expected.total,
                },
                "{} query {i}",
                case.name
            );
        }
    }
}

#[test]
fn a_later_better_match_displaces_the_last_tied_hit() {
    let index = Index::new(
        CURRENT,
        (0..=LIMIT).map(|i| Message {
            id: i as u64,
            at_ms: if i == LIMIT { i64::MAX } else { i64::MIN },
            title: "A".into(),
            folded_title: "a".into(),
            folded_search: "a".into(),
        }),
    );
    let q = Query {
        snapshot: CURRENT,
        request: 1,
        folded: "a",
        terms: &["a"],
    };
    let matches = index.find(&q, &AtomicBool::new(false)).unwrap();
    assert_eq!(matches.total, LIMIT + 1);
    assert_eq!(matches.ids[0], LIMIT as u64);
    assert_eq!(matches.ids[1..], (0..LIMIT as u64 - 1).collect::<Vec<_>>());
}

#[test]
fn stale_or_cancelled_requests_never_return_a_batch() {
    let index = Index::new(CURRENT, []);
    let mut q = Query {
        snapshot: CURRENT,
        request: 3,
        folded: "",
        terms: &[],
    };
    assert_eq!(
        index.find(&q, &AtomicBool::new(true)),
        Err(Interrupted::Cancelled)
    );
    for snapshot in [
        SnapshotId {
            profile_epoch: 2,
            ..CURRENT
        },
        SnapshotId {
            revision: 4,
            ..CURRENT
        },
    ] {
        q.snapshot = snapshot;
        assert_eq!(
            index.find(&q, &AtomicBool::new(false)),
            Err(Interrupted::WrongSnapshot)
        );
    }
}
