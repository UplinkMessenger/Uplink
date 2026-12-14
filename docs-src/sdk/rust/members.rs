use serde_json::{json, Value};
use uplink_core::{ChatEvent, HistoryPolicy, Hub, Keys, MembersState, Space, SpaceChat};

#[tokio::main]
async fn main() -> Result<(), uplink_core::Error> {
    let owner = Keys::from_hex(&std::env::var("UPLINK_KEY").unwrap_or_default())?;
    // Members' public keys (66 hex), as your platform knows them, and an id.
    let args: Vec<String> = std::env::args().collect();
    let (alice, bob, bob_id) = (args[1].clone(), args[2].clone(), args[3].clone());

    // #region create
    let space = Space::create_members_only("Acme Pro", &owner);
    // No link: keep the space itself. It holds the space's secret, so keep it as safe as the key.
    let _ = std::fs::write("acme-pro.json", json!({"space": space.to_invite_json()}).to_string());
    let hub = Hub::connect("wss://satellite.im/hub", owner, "acme-server").await?;
    let chat = SpaceChat::open(&hub, space.clone(), "Acme").await?;
    // The first change signs the first list and makes the first key.
    chat.set_history_policy(HistoryPolicy::FromJoin)?;
    // #endregion

    // #region add
    chat.add_member(&alice)?; // signed, and an invite goes to her on the hub
    // Many in one signed update; whoever is already a member is passed over.
    chat.add_members(&[alice.clone(), bob.clone()])?;
    // #endregion

    // #region list
    if let Some(l) = chat.member_list() {
        println!("{} {} {} {:?}", l.version, l.epoch, l.count, l.policy);
    }
    for m in chat.members().unwrap_or_default() {
        println!("{} {} {}", m.id, m.key, m.joined_at); // None until every page is here
    }
    // #endregion

    // #region policy
    chat.set_history_policy(HistoryPolicy::All)?; // every key there has been
    chat.set_history_policy(HistoryPolicy::FromJoin)?; // nothing said before they joined
    chat.set_history_policy(HistoryPolicy::LastDays(30))?; // and what was said in the 30 days before
    // #endregion

    // #region remove
    chat.remove_member(&bob_id)?; // a new key, given to everyone but Bob
    chat.remove_members(&[bob_id.clone()])?; // many in one update: 1,000 at most
    // #endregion

    // #region events
    let mut events = chat.events();
    tokio::spawn(async move {
        while let Ok(e) = events.recv().await {
            match e {
                ChatEvent::Members(l) => println!("the list is now version {}", l.version),
                ChatEvent::Removed { .. } => println!("this install was put out of the space"), // and the chat closes
                _ => {}
            }
        }
    });
    // Whether the relay keeps whoever isn't on the list out of the room.
    println!("{}", chat.relay_checks_members());
    // #endregion

    // #region keep
    let kept = json!({"space": space.to_invite_json(), "members": chat.members_state()});
    let _ = std::fs::write("acme-pro.json", kept.to_string());
    // The next run:
    let kept: Value = serde_json::from_str(&std::fs::read_to_string("acme-pro.json").unwrap_or_default())
        .unwrap_or_default();
    let space = Space::from_invite_json(&kept["space"]).ok_or(uplink_core::Error::Other("no space kept".into()))?;
    let members = MembersState::from_json(&kept["members"], &space.owner, &space.chat_room());
    let again = SpaceChat::open_with(&hub, space, "Acme", None, Some(members)).await?;
    // #endregion

    // #region join
    let me = Keys::from_hex(&std::env::var("MEMBER_KEY").unwrap_or_default())?;
    println!("{}", me.public_hex()); // what the owner adds
    let member_hub = Hub::connect("wss://satellite.im/hub", me, "acme-app").await?;
    let (tx, mut invites) = tokio::sync::mpsc::unbounded_channel();
    let listening = SpaceChat::on_invite(&member_hub, move |i| {
        let _ = tx.send(i);
    });
    if let Some(invite) = invites.recv().await {
        listening.abort();
        let pro =
            SpaceChat::open_with(&member_hub, invite.space, "Ada", None, Some(invite.members)).await?;
        // Keep the space and pro.members_state() the same way, to open it again.
        pro.close();
    }
    // #endregion

    for c in [chat, again] {
        c.close();
    }
    hub.close();
    member_hub.close();
    Ok(())
}
