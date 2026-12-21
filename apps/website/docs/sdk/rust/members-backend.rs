use std::collections::HashSet;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use serde_json::{json, Value};
use uplink_core::{HistoryPolicy, Hub, Keys, MembersState, Space, SpaceChat};

/// After every change: it holds the space's keys.
fn save(kept: &Value, chat: &SpaceChat) {
    let state = json!({"space": kept["space"], "members": chat.members_state()});
    let _ = std::fs::write("acme-pro.json", state.to_string());
}

fn now_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64)
}

#[tokio::main]
async fn main() -> Result<(), uplink_core::Error> {
    let keys = Keys::from_hex(&std::env::var("UPLINK_KEY").unwrap_or_default())?;
    // As the space's owner kept it.
    let kept: Value = serde_json::from_str(&std::fs::read_to_string("acme-pro.json").unwrap_or_default())
        .unwrap_or_default();
    let space = Space::from_invite_json(&kept["space"]).ok_or(uplink_core::Error::Other("no space kept".into()))?;
    let subscribed: Vec<String> = Vec::new(); // public keys of who paid since the last run
    let lapsed: HashSet<String> = HashSet::new(); // public keys of whose subscription ran out

    // #region open
    let hub = Hub::connect("wss://satellite.im/hub", keys, "backend").await?;
    let members = MembersState::from_json(&kept["members"], &space.owner, &space.chat_room());
    let chat = SpaceChat::open_with(&hub, space, "Admin", None, Some(members)).await?;
    // #endregion

    // #region renewals
    if !subscribed.is_empty() {
        chat.add_members(&subscribed)?; // one signed update; each gets an invite
    }
    let out: Vec<String> = chat
        .members()
        .unwrap_or_default()
        .into_iter()
        .filter(|m| lapsed.contains(&m.key))
        .map(|m| m.id)
        .collect();
    for lot in out.chunks(1000) {
        chat.remove_members(lot)?; // 1,000 an update
    }
    save(&kept, &chat);
    // #endregion

    // #region tick
    chat.set_history_policy(HistoryPolicy::LastDays(30))?;
    let mut hourly = tokio::time::interval(Duration::from_secs(60 * 60));
    loop {
        hourly.tick().await;
        if chat.tick(now_ms(), None)? {
            save(&kept, &chat); // under LastDays, a new key once a day
        }
    }
    // #endregion
}
