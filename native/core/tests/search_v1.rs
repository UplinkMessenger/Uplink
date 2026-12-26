// Messages found as fixtures/search_v1.json says. test/ui/command_palette/command_search_v1_test.dart holds the
// search on the screen to the same file.
use serde::Deserialize;
use uplink_core::search::{SearchMessage, search_add, search_find, search_open};

#[derive(Deserialize)]
struct Fixture {
    snapshots: Vec<Case>,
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
    id: usize,
    at_ms: i64,
    copies: Option<usize>,
    title: String,
    folded_title: String,
    folded_search: String,
}

#[derive(Deserialize)]
struct Expected {
    typed: String,
    ids: Vec<usize>,
    total: u32,
}

#[test]
fn finds_what_the_palette_shows() {
    let fixture: Fixture = serde_json::from_str(include_str!("../fixtures/search_v1.json")).unwrap();
    for case in fixture.snapshots {
        let search = search_open();
        let (mut ids, mut rows) = (Vec::new(), Vec::<Row>::new());
        for row in case.rows {
            // A message that changed is in the place it had.
            match rows.iter_mut().find(|before| before.id == row.id) {
                Some(before) => *before = row,
                None => rows.push(row),
            }
        }
        for row in &rows {
            let about = row.folded_search.strip_prefix(&row.folded_title).and_then(|rest| rest.strip_prefix('\n')).unwrap();
            let copies = row.copies.unwrap_or(1);
            ids.extend((0..copies).map(|n| row.id + n));
            let messages = (0..copies).map(|n| SearchMessage { at: row.at_ms, title: &row.title, about: (n == 0).then_some(about) });
            search_add(search, messages.collect());
        }
        for (ask, expected) in case.queries.into_iter().enumerate() {
            let found = search_find(search, &expected.typed, ask as i64).unwrap();
            let found = (found.places.into_iter().map(|place| ids[place as usize]).collect(), found.total);
            assert_eq!(found, (expected.ids, expected.total), "{}: {}", case.name, expected.typed);
        }
    }
}
