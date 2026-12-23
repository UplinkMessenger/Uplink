//! Same synthetic candidates and eight edits as command_palette_bench.dart.
//! Measures only native copying, index construction and ranking. No FFI or UI.
use std::hint::black_box;
use std::sync::atomic::AtomicBool;
use std::time::Instant;

use uplink_compute::{Index, Message, Query, SnapshotId};

fn percentile(sorted: &[u128], p: usize) -> u128 {
    sorted[(sorted.len() * p).div_ceil(100) - 1]
}

fn main() {
    let verify = std::env::args().any(|arg| arg == "--hits");
    let key = SnapshotId {
        profile_epoch: 1,
        revision: 1,
    };
    let cancel = AtomicBool::new(false);
    let edits = [
        "b",
        "bo",
        "board",
        "pass",
        "flight 1",
        "harbor gate",
        "excluded",
        "missing",
    ];
    for chats in [10, 34, 125, 334, 1667] {
        let mut input = Vec::with_capacity(chats * 30);
        for c in 0..chats {
            for i in (1..=30).rev() {
                let id = (31 * c + i) as u64;
                let title =
                    format!("Boarding pass for flight {c}, seat {i}. Please meet at the gate.");
                // The fixture is ASCII. Runtime folding belongs to Dart.
                let folded_title = title.to_ascii_lowercase();
                input.push(Message {
                    id,
                    at_ms: id as i64 * 1000,
                    title,
                    folded_search: format!("{folded_title}\nharbor\nharbor "),
                    folded_title,
                });
            }
        }
        let mut setups = Vec::new();
        let mut edits_us = Vec::new();
        for run in 0..7 {
            let start = Instant::now();
            let index = Index::new(key, black_box(input.clone()));
            let setup = start.elapsed().as_micros();
            if run > 0 {
                setups.push(setup);
            }
            for (i, folded) in edits.iter().enumerate() {
                let terms: Vec<_> = folded.split_ascii_whitespace().collect();
                let q = Query {
                    snapshot: key,
                    request: i as u64,
                    folded,
                    terms: &terms,
                };
                let start = Instant::now();
                let found = black_box(index.find(black_box(&q), &cancel).unwrap());
                let elapsed = start.elapsed().as_micros();
                assert_eq!(
                    found.ids.is_empty(),
                    matches!(*folded, "excluded" | "missing")
                );
                if verify && run == 0 {
                    println!("hits {} {i} {} {:?}", input.len(), found.total, found.ids);
                }
                if run > 0 {
                    edits_us.push(elapsed);
                }
            }
        }
        setups.sort_unstable();
        edits_us.sort_unstable();
        println!(
            "rows={} copy_and_build_p50_us={} edit_p50_us={} edit_p95_us={}",
            input.len(),
            percentile(&setups, 50),
            percentile(&edits_us, 50),
            percentile(&edits_us, 95)
        );
    }
}
