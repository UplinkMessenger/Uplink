# Control who can post, comment and moderate

> Give moderators specific permissions, let newcomers read or comment, and manage bans. Learn what people with the room link can still see.

> **TypeScript compatibility.** Reactions, pinning and comment controls require a [newer source build](https://uplinkmessenger.com/docs/sdk/install/#source) than npm 0.1.0.

Who may do what in a space is written in its **roster**: the roles, who has which, who is banned and who is muted. Every roster is signed, by the owner or an admin the owner named, and every app and library checks the signature against the owner in the space's link before believing it. A relay can't change it, and nor can anyone in the space without that standing.

## Read it

```ts
const roster = chat.roster;
console.log(roster.roleOf(id).name); // Admin, Moderator, Member, or one of the space's own
console.log(roster.can(id, 'chat')); // may they write?
console.log(roster.version, roster.sig !== null); // signed by the owner or an admin?
```

```rust
let roster = chat.roster();
println!("{}", roster.role_of(id).name); // Admin, Moderator, Member, or one of the space's own
println!("{}", roster.can(id, Perm::Chat)); // may they write?
println!("{} {}", roster.version, roster.sig.is_some()); // signed by the owner or an admin?
```

```go
roster := chat.Roster()
fmt.Println(roster.RoleOf(id).Name)           // Admin, Moderator, Member, or one of the space's own
fmt.Println(roster.Can(id, uplink.PermChat))  // may they write?
fmt.Println(roster.Version, roster.Sig != "") // signed by the owner or an admin?
```

```dart
final roster = chat.roster;
print(roster.roleOf(id).name); // Admin, Moderator, Member, or one of the space's own
print(roster.can(id, Perm.chat)); // may they write?
print('${roster.version} ${roster.sig != null}'); // signed by the owner or an admin?
```

## The roles a space starts with

| Role | Rank | May |
| --- | --- | --- |
| **Admin** | 30 | Everything, and change the roster. Named by the owner alone. |
| **Moderator** | 20 | `speak`, `video`, `chat`, `invite`, `muteOthers`, `removeMembers`, `manageMessages` |
| **Member** | 10 | `speak`, `video`, `chat`, `invite` |

In a files space, members and moderators have `uploadFiles` too, and moderators `manageFiles`. Whoever has no role is a newcomer, given the role the roster names for newcomers: Member, unless you change it. The owner is above every role.

| Permission | Lets them |
| --- | --- |
| `chat` | Write in the chat: posts, and comments under them. |
| `comment` | Write in a thread, under a post, at every depth, and nowhere else; and react ([a feed](https://uplinkmessenger.com/docs/sdk/moderation/#feed)). Whoever has `chat` may comment too, so a role with `chat` need not name it. |
| `speak`, `video` | Talk and show their camera in the space's calls. |
| `invite` | Share the space with others, in the app. |
| `manageMessages` | Delete the messages of people ranked below them, turn comments on their posts off and on, and pin messages. |
| `removeMembers` | Remove people ranked below them. |
| `muteOthers` | Mute people ranked below them in calls. |
| `ban` | Ban people ranked below them. |
| `uploadFiles`, `manageFiles` | Add files to a files space, and take anyone's away. |

## Give a role

```ts
chat.setRole(id, 'moderator');
chat.grantAdmin(id); // the owner alone
```

```rust
chat.set_role(id, Role::MODERATOR)?;
chat.grant_admin(id)?; // the owner alone
```

```go
chat.SetRole(id, uplink.RoleModerator)
chat.GrantAdmin(id) // the owner alone
```

```dart
chat.setRole(id, Role.moderator);
chat.grantAdmin(id); // the owner alone
```

The owner and admins give roles. Only the owner names admins, because an admin's standing is the owner's own signature over their id.

## Ban, remove, mute and delete

```ts
chat.ban(id); // out now, and kept out
chat.unban(id);
chat.remove(id); // out now; they may come back
chat.mute(id, true); // their microphone, in the space's calls
chat.delete(messageId); // anyone's message, with manageMessages
```

```rust
chat.ban(id)?; // out now, and kept out
chat.unban(id)?;
chat.remove(id)?; // out now; they may come back
chat.mute(id, true)?; // their microphone, in the space's calls
chat.delete(message_id)?; // anyone's message, with manageMessages
```

```go
chat.Ban(id) // out now, and kept out
chat.Unban(id)
chat.Remove(id)        // out now; they may come back
chat.Mute(id, true)    // their microphone, in the space's calls
chat.Delete(messageID) // anyone's message, with manageMessages
```

```dart
chat.ban(id); // out now, and kept out
chat.unban(id);
chat.remove(id); // out now; they may come back
chat.mute(id, on: true); // their microphone, in the space's calls
chat.delete(messageId); // anyone's message, with manageMessages
```

| Call | What happens | Who may |
| --- | --- | --- |
| Ban | Written in the roster: they are put out, and everyone's apps drop what they write from then on. | The owner and admins. |
| Remove | They are put out now, and may come back. | Those with `removeMembers`: moderators up. |
| Mute | Written in the roster: their microphone is off in the space's calls until unmuted. They can still write. | The owner and admins. |
| Delete | The message is taken away for everyone. | Its writer; those with `manageMessages`: moderators up. |

Each acts only on someone ranked below you. A call that isn't allowed fails at once and says nothing to the space.

## Pins and comments turned off

| Call | What happens | Who may |
| --- | --- | --- |
| Pin | The space's list of pinned messages, up to 20 in order, changes for everyone ([Pinned messages](https://uplinkmessenger.com/docs/sdk/chat/#pins)). | The owner; anyone not banned with `manageMessages`: moderators up. |
| Turn comments off or on | Comments under one post are set aside, or shown again, for everyone ([Comments turned off](https://uplinkmessenger.com/docs/sdk/chat/#comments)). | The post's writer; the owner; those with `manageMessages` ranked above the writer. |

`mayPin` and `mayTurnComments(id)` say whether you may, so an app shows the button only to those who may use it. Every reader holds these to the roster it holds now, not to the one when they were said: the list that counts is the newest from someone the roster now lets pin, so taking `manageMessages` from a moderator takes their pins with it, and a switch from someone the roster no longer lets turn comments stops counting.

## Roles of your own, and readers

```ts
chat.updateRoster((r) => {
  r.roles.push(new Role({ id: 'reader', name: 'Reader', rank: 5, perms: ['speak'] }));
  r.newcomer = 'reader'; // whoever comes reads, and writes once given a role
});
```

```rust
chat.update_roster(|r| {
    r.roles.push(Role {
        id: "reader".into(),
        name: "Reader".into(),
        rank: 5,
        perms: [Perm::Speak].into(),
        extra: vec![],
        color: None,
        rest: Default::default(),
    });
    r.newcomer = "reader".into(); // whoever comes reads, and writes once given a role
})?;
```

```go
chat.UpdateRoster(func(r *uplink.Roster) {
	r.Roles = append(r.Roles, uplink.Role{
		ID: "reader", Name: "Reader", Rank: 5,
		Perms: map[uplink.Perm]bool{uplink.PermSpeak: true},
	})
	r.Newcomer = "reader" // whoever comes reads, and writes once given a role
})
```

```dart
chat.updateRoster((r) {
  r.roles.add(Role(id: 'reader', name: 'Reader', rank: 5, perms: {Perm.speak}));
  r.newcomer = 'reader'; // whoever comes reads, and writes once given a role
});
```

Change the roster with a function: it is handed a copy of the one held, and what it leaves is signed and said to the space. Here a Reader role without `chat` is added, and made what newcomers are: people can read, and write once a moderator gives them Member.

## A feed: leaders post, everyone comments

```ts
chat.updateRoster((r) => {
  r.roles.push(new Role({ id: 'commenter', name: 'Commenter', rank: 5, perms: ['invite', 'comment'] }));
  r.newcomer = 'commenter'; // whoever comes comments under posts
});
chat.setRole(id, 'member'); // a leader: posts, and comments too
const post = await chat.send('Long BTC into the close.');
const comment = await chat.send('Stop under the 4h low?', { thread: post.id }); // a comment, under the post
await chat.send('Yes, and out at 66k.', { thread: comment.id }); // a reply, under the comment
chat.react(post.id, '🔥'); // whoever may comment does all three, at every depth
```

```rust
chat.update_roster(|r| {
    r.roles.push(Role::new("commenter", "Commenter", 5, [Perm::Invite, Perm::Comment]));
    r.newcomer = "commenter".into(); // whoever comes comments under posts
})?;
chat.set_role(id, Role::MEMBER)?; // a leader: posts, and comments too
let post = chat.send("Long BTC into the close.").await?;
let comment = chat.send_with("Stop under the 4h low?", None, Some(&post.id)).await?; // a comment, under the post
chat.send_with("Yes, and out at 66k.", None, Some(&comment.id)).await?; // a reply, under the comment
chat.react(&post.id, "🔥")?; // whoever may comment does all three, at every depth
```

```go
chat.UpdateRoster(func(r *uplink.Roster) {
	r.Roles = append(r.Roles, uplink.Role{
		ID: "commenter", Name: "Commenter", Rank: 5,
		Perms: map[uplink.Perm]bool{uplink.PermInvite: true, uplink.PermComment: true},
	})
	r.Newcomer = "commenter" // whoever comes comments under posts
})
chat.SetRole(id, uplink.RoleMember) // a leader: posts, and comments too
post, err := chat.Send("Long BTC into the close.")
if err != nil {
	log.Fatal(err)
}
// A comment, under the post.
comment, err := chat.SendWith("Stop under the 4h low?", uplink.SendOptions{Thread: post.ID})
if err != nil {
	log.Fatal(err)
}
// A reply, under the comment, and a reaction: whoever may comment does all three, at every depth.
chat.SendWith("Yes, and out at 66k.", uplink.SendOptions{Thread: comment.ID})
chat.React(post.ID, "🔥")
```

```dart
chat.updateRoster((r) {
  r.roles.add(Role(id: 'commenter', name: 'Commenter', rank: 5, perms: {Perm.invite, Perm.comment}));
  r.newcomer = 'commenter'; // whoever comes comments under posts
});
chat.setRole(id, Role.member); // a leader: posts, and comments too
final post = await chat.send('Long BTC into the close.');
final comment = await chat.send('Stop under the 4h low?', thread: post.id); // a comment, under the post
await chat.send('Yes, and out at 66k.', thread: comment.id); // a reply, under the comment
chat.react(post.id, '🔥'); // whoever may comment does all three, at every depth
```

A feed is a space where a few post and everyone else answers under a post, in its thread: a trading desk's calls, a channel of announcements with talk under each. The `comment` permission is that. Whoever has it without `chat` writes in a thread and nowhere else; Member and up post and comment both. So give newcomers a role with `comment`, and your leaders Member.

A leader may turn comments off on a post of their own, as they send it or later ([Comments turned off](https://uplinkmessenger.com/docs/sdk/chat/#comments)). The owner and moderators pin the posts that matter at the top ([Pinned messages](https://uplinkmessenger.com/docs/sdk/chat/#pins)); a leader whose role has `manageMessages` pins too, and deletes what those ranked below write.

A commenter writes at every depth of a thread: a comment on a post, a reply to a comment, and a reply to that ([Threads, three levels deep](https://uplinkmessenger.com/docs/sdk/chat/#threads)). They react too ([Reactions](https://uplinkmessenger.com/docs/sdk/chat/#reactions)). Only a post takes `chat`.

Every reader holds writers to it. Posting with only `comment` fails at once ("this space's roles let you comment, not post"), and a post from such a writer is dropped by every app and library. [`<uplink-chat mode="feed">`](https://uplinkmessenger.com/docs/sdk/web/#feed) lays a space out as posts with their comments, and [the dashboard](https://uplinkmessenger.com/docs/sdk/dashboard/#write) sets the roster up in one choice. For the room anyone talks in beside it, use a second space where newcomers write as members.

> **Older Uplink apps.** An Uplink app from before `comment` leaves out what someone who may only comment writes, until it is updated. Members' posts and comments show everywhere. An app that doesn't know replies yet shows them as comments on their post.

## Keep the roster where newcomers find it

```ts
chat.announceRoster();
```

```rust
chat.announce_roster()?;
```

```go
chat.AnnounceRoster()
```

```dart
chat.announceRoster();
```

Someone joining learns the roster from what the relay kept, or from someone there. In a busy space the roster can fall out of what the relay hands over, so whoever runs the space says it again now and then: the same signed roster, so it changes nothing. `uplink keep` does this for you.

> **Change it from the newest.** Every roster has a version, and apps take only one newer than they hold. Change it once the newest has been heard (the `roster` event, or `uplink roster`): a change made from an older one carries a version the others are already past, so whoever heard the newest ignores it.

---

This page on the web: https://uplinkmessenger.com/docs/sdk/moderation/
