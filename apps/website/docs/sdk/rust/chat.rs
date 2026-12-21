use uplink_core::{ChatEvent, Hub, Keys, SendOptions, Space, SpaceChat, ThreadNode};

#[tokio::main]
async fn main() -> Result<(), uplink_core::Error> {
    let keys = Keys::from_hex(&std::env::var("UPLINK_KEY").unwrap_or_default())?;
    let space = Space::from_link(&std::env::var("UPLINK_SPACE").unwrap_or_default())?;
    let hub = Hub::connect("wss://satellite.im/hub", keys, "acme-server").await?;

    // #region open
    let chat = SpaceChat::open(&hub, space, "Acme").await?;
    // #endregion

    // #region history
    for m in chat.messages() {
        println!("{} {} {}", m.name, m.text, m.at);
    }
    // #endregion

    // #region events
    let mut events = chat.events();
    tokio::spawn(async move {
        while let Ok(e) = events.recv().await {
            match e {
                ChatEvent::Message(m) => println!("{}: {}", m.name, m.text),
                ChatEvent::Edited { id, text, .. } => println!("{id} now says {text}"),
                ChatEvent::Deleted { id, .. } => println!("{id} was taken away"),
                ChatEvent::Hello(p) => println!("{} is here", p.name),
                ChatEvent::Left { id } => println!("{id} left"),
                ChatEvent::Reaction { id, from, emoji, on } => {
                    println!("{from} {} {emoji} on {id}", if on { "reacted" } else { "took back" })
                }
                ChatEvent::Pins(ids) => println!("{} pinned messages", ids.len()),
                ChatEvent::Comments { id, open } => {
                    println!("comments on {id} are {}", if open { "on" } else { "off" })
                }
                ChatEvent::Removed { banned } => println!("{}", if banned { "banned" } else { "removed" }),
                ChatEvent::Closed { .. } => println!("the connection closed"),
                _ => {}
            }
        }
    });
    // #endregion

    // #region send
    let hi = chat.send("Hello, everyone").await?;
    chat.send_with("Hello to you", Some(&hi.id), None).await?;
    chat.send_with("A thread under it", None, Some(&hi.id)).await?;
    // #endregion

    // #region threads
    let post = chat.send("Long BTC into the close.").await?;
    let comment = chat.send_with("In with you.", None, Some(&post.id)).await?; // depth 1, a comment
    let reply = chat.send_with("Where is your stop?", None, Some(&comment.id)).await?; // depth 2, a reply
    let last = chat.send_with("Under the 4h low.", None, Some(&reply.id)).await?; // depth 3, the deepest
    println!("{:?} {:?} {}", last.thread, last.parent, last.depth); // Some(post) Some(reply) 3
    if let Err(e) = chat.send_with("One more", None, Some(&last.id)).await {
        println!("{e}"); // too deep: replies nest 3 levels at most
    }
    // #endregion

    // #region tree
    fn show(n: &ThreadNode) {
        let text = n.message.as_ref().map_or("(deleted)", |m| m.text.as_str());
        println!("{}{text}", "  ".repeat(n.depth));
        n.children.iter().for_each(show);
    }
    if let Some(tree) = chat.tree(&post.id) {
        show(&tree);
    }
    let under: Vec<String> = chat.children(&comment.id).into_iter().map(|m| m.text).collect();
    println!("{under:?}"); // what is right under the comment
    println!("{} {}", chat.child_count(&comment.id), chat.reply_count(&post.id)); // 1 3
    // #endregion

    // #region deleted
    chat.delete(&comment.id)?;
    if chat.child_count(&comment.id) > 0 {
        println!("show a placeholder: its replies stay under it");
    }
    // #endregion

    // #region reactions
    chat.react(&post.id, "🔥")?;
    chat.react(&post.id, "👍")?;
    chat.unreact(&post.id, "👍")?;
    for r in chat.reactions(&post.id) {
        println!("{} {} {:?} {}", r.emoji, r.count, r.by, r.mine); // 🔥 1 [your id] true
    }
    // #endregion

    // #region pins
    if chat.may_pin() {
        let rules = chat.send("Read the rules before you post.").await?;
        chat.pin(&post.id)?; // pinned message #1
        chat.pin(&rules.id)?; // now #1, and the post #2
        chat.set_pins(&[post.id.clone(), rules.id.clone()])?; // or the whole list at once, #1 first
        chat.unpin(&rules.id)?;
    }
    println!("{} pinned messages", chat.pins().len()); // the ids, #1 first
    for (i, m) in chat.pinned().iter().enumerate() {
        println!("Pinned message #{}: {}", i + 1, m.text); // the ones held
    }
    // #endregion

    // #region comments
    let off = SendOptions { comments_off: true, ..SendOptions::default() };
    let call = chat.send_options("Short ETH here. No comments on this one.", &off).await?;
    println!("{}", chat.comments_open(&call.id)); // false
    if let Err(e) = chat.send_with("In with you.", None, Some(&call.id)).await {
        println!("{e}"); // not allowed: comments are turned off on this post
    }
    if chat.may_turn_comments(&post.id) {
        chat.set_comments(&post.id, false)?; // off for everyone, from now
    }
    chat.set_comments(&call.id, true)?; // on again
    // #endregion

    // #region edit
    chat.edit(&hi.id, "Hello, everyone!")?;
    chat.delete(&hi.id)?;
    // #endregion

    // #region typing
    chat.typing(true)?;
    // #endregion

    // #region people
    for p in chat.people() {
        println!("{} {} {}", p.id, p.name, p.username.unwrap_or_default());
    }
    // #endregion

    // #region close
    chat.close();
    hub.close();
    // #endregion
    Ok(())
}
