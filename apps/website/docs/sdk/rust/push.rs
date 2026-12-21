use std::collections::HashMap;
use std::time::{SystemTime, UNIX_EPOCH};

use uplink_core::{push, Hub, Keys, Platform, PushKind, PushRegistration, Space, SpaceChat};

#[tokio::main]
async fn main() -> Result<(), uplink_core::Error> {
    let keys = Keys::from_hex(&std::env::var("UPLINK_KEY").unwrap_or_default())?;
    let space = Space::from_link(&std::env::var("UPLINK_SPACE").unwrap_or_default())?;
    let hub = Hub::connect("wss://satellite.im/hub", keys, "acme-phone").await?;
    let chat = SpaceChat::open(&hub, space, "Ada").await?;
    let token = std::env::var("DEVICE_TOKEN").unwrap_or_default(); // from APNs or FCM, as your app was given it
    let data: HashMap<String, String> = HashMap::new(); // a push's data, as your app is handed it: u, s, h
    let now = SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64);

    // #region register
    let wants = vec![PushKind::LeaderPost, PushKind::ReplyToMe];
    let reg = PushRegistration {
        platform: Platform::Apns, // on Android: Platform::Fcm, and no env or app
        token,
        wants: wants.clone(),
        env: Some("production".into()),
        app: Some("com.acme.app".into()),
        ios: None,
    };
    chat.register_push(&reg).await?; // again whenever the token changes
    // #endregion

    // #region open
    let chats = HashMap::from([(chat.push_keys().scope, &chat)]); // every chat this device registered, by scope
    let s = data.get("s").cloned().unwrap_or_default();
    let h = data.get("h").cloned().unwrap_or_default();
    if let Some(which) = chats.get(&s) {
        // None unless sealed for that space and signed.
        if let Some(hint) = push::open_hint_b64(&which.push_keys(), &h) {
            match push::hint_shows(&hint, hub.id(), &which.roster(), &wants, now) {
                Some(PushKind::ReplyToMe) => println!("{} replied to you", hint.name),
                Some(PushKind::LeaderPost) => println!("{} posted", hint.name),
                None => {}
            }
            println!("{} {:?}", hint.id, hint.thread); // open the chat at this message: its words are only there
        }
    }
    // #endregion

    // #region unregister
    chat.unregister_push().await?; // this space
    push::unregister_all(&hub).await?; // signing out: every space, on this device
    // #endregion

    chat.close();
    hub.close();
    Ok(())
}
