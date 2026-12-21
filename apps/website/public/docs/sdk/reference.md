# Names in each language

> Every call and event, side by side in TypeScript, Rust, Go and Dart.

> **TypeScript compatibility.** Reactions, pins, members-only spaces and push registration require a [newer source build](https://uplinkmessenger.com/docs/sdk/install/#source) than npm 0.1.0.

The same calls in each library, named the way each language names things: camelCase getters in TypeScript and Dart, snake_case methods in Rust, exported names and explicit errors in Go. Every one is described on its own page; this is for finding your way across.

In Rust, `?` marks a call that answers a `Result`. In Go, those calls answer an `error` too, and the ones that wait take a `context.Context` first.

## Keys

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Make a key | `Keys.generate()` | `Keys::generate()` | `uplink.GenerateKeys()` | `Keys.generate()` |
| Load one | `Keys.fromHex(hex)` | `Keys::from_hex(hex)?` | `uplink.KeysFromHex(hex)` | `Keys.fromHex(hex)` |
| Its secret | `keys.scalarHex` | `keys.scalar_hex()` | `keys.ScalarHex()` | `keys.scalarHex` |
| Its public key | `keys.publicHex` | `keys.public_hex()` | `keys.PublicHex()` | `keys.publicHex` |
| Its id | `keys.id` | `keys.id()` | `keys.ID()` | `keys.id` |

## Spaces

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Make a space | `Space.create(name, keys)` | `Space::create(name, Some(&keys))` | `uplink.CreateSpace(name, keys)` | `Space.create(name, keys)` |
| Another kind | `space.withKind('voice')` | `space.with_kind(SpaceKind::Voice)` | `space.WithKind(uplink.KindVoice)` | `space.withKind(SpaceKind.voice)` |
| On your relay | `space.onRelay(host)` | `space.on_relay(host)` | `space.OnRelay(host)` | `space.onRelay(host)` |
| Its link | `space.link` | `space.link()` | `space.Link()` | `space.link` |
| From a link | `Space.fromLink(link)` | `Space::from_link(link)?` | `uplink.SpaceFromLink(link)` | `Space.fromLink(link)` |
| Its name, kind, relay | `space.name, .kind, .relay` | `space.name, .kind, .relay` | `space.Name, .Kind, .Relay` | `space.name, .kind, .relay` |
| Its owner's id | `space.ownerId` | `space.owner_id()` | `space.OwnerID()` | `space.ownerId` |
| A members-only space | `Space.createMembersOnly(name, keys)` | `Space::create_members_only(name, &keys)` | `uplink.CreateMembersOnlySpace(name, keys)` | `Space.createMembersOnly(name, keys)` |
| Whether it is one | `space.membersOnly` | `space.members_only` | `space.MembersOnly` | `space.membersOnly` |
| Its link, where it is one | throws an `Error` | `""` | `""` | throws a `StateError` |
| Keep it, read it back | `space.toInviteJson()`, `Space.fromInviteJson(j)` | `space.to_invite_json()`, `Space::from_invite_json(&j)` | `space.InviteJSON()`, `uplink.SpaceFromInviteJSON(j)` | `space.toInviteJson()`, `Space.fromInviteJson(j)` |

## Connecting

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Connect | `await Hub.connect(url, keys, device)` | `Hub::connect(url, keys, device).await?` | `uplink.Connect(ctx, url, keys, device)` | `await Hub.connect(url, keys, device)` |
| Signed in as | `hub.id` | `hub.id()` | `hub.ID()` | `hub.id` |
| Wait until it closes | the chat's closed event | the chat's Closed event | `<-hub.Done()` | the chat's ChatClosed event |
| Close | `hub.close()` | `hub.close()` | `hub.Close()` | `await hub.close()` |

## Chat

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Open | `await SpaceChat.open(hub, space, name)` | `SpaceChat::open(&hub, space, name).await?` | `uplink.OpenChat(ctx, hub, space, name)` | `await SpaceChat.open(hub, space, name)` |
| Open with a roster held from before | `SpaceChat.open(hub, space, name, { roster })` | `SpaceChat::open_with_roster(&hub, space, name, Some(roster)).await?` | `uplink.OpenChat(ctx, hub, space, name, uplink.WithRoster(r))` | `SpaceChat.open(hub, space, name, roster: r)` |
| Listen | `const stop = chat.on((e) => …)` | `let mut rx = chat.events()` | `off := chat.On(func(e uplink.ChatEvent) {…})` | `chat.events.listen((e) {…})` |
| What is held | `chat.messages` | `chat.messages()` | `chat.Messages()` | `chat.messages` |
| Who is there | `chat.people` | `chat.people()` | `chat.People()` | `chat.people` |
| Your name in it | `chat.name` | `chat.name()` | `chat.Name()` | `chat.name` |
| Change it | `chat.rename(name)` | `chat.rename(name)` | `chat.Rename(name)` | `chat.rename(name)` |
| Send | `await chat.send(text)` | `chat.send(text).await?` | `chat.Send(text)` | `await chat.send(text)` |
| Reply, thread | `chat.send(text, { replyTo, thread })` | `chat.send_with(text, reply_to, thread)` | `chat.SendWith(text, uplink.SendOptions{ReplyTo, Thread})` | `chat.send(text, replyTo:, thread:)` |
| With cards | `chat.send(text, { embeds: [{ kind, title, … }] })` | `chat.send_embeds(text, &[Embed::new(kind).title(…)]).await?` | `chat.SendWith(text, uplink.SendOptions{Embeds: []uplink.Embed{…}})` | `await chat.send(text, embeds: [Embed(kind, title: …)])` |
| Cards, any of the above | `chat.send(text, { embeds, replyTo, thread })` | `chat.send_full(text, &embeds, reply_to, thread).await?`, or `chat.send_options(text, &SendOptions { … }).await?` | `chat.SendWith(text, uplink.SendOptions{Embeds, ReplyTo, Thread})` | `chat.send(text, embeds:, replyTo:, thread:)` |
| A message's cards | `message.embeds` | `m.embeds` | `m.Embeds` | `message.embeds` |
| Check a card | `checkEmbed(card)` | `card.check()?` | `card.Check()` | `card.check()` |
| Edit | `chat.edit(id, text)` | `chat.edit(id, text)?` | `chat.Edit(id, text)` | `chat.edit(id, text)` |
| Delete | `chat.delete(id)` | `chat.delete(id)?` | `chat.Delete(id)` | `chat.delete(id)` |
| Typing | `chat.typing(true)` | `chat.typing(true)?` | `chat.Typing(true)` | `chat.typing(true)` |
| Close | `chat.close()` | `chat.close()` | `chat.Close()` | `await chat.close()` |

## Threads and reactions

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Under a post, comment or reply | `chat.send(text, { thread: id })` | `chat.send_with(text, None, Some(id)).await?` | `chat.SendWith(text, uplink.SendOptions{Thread: id})` | `chat.send(text, thread: id)` |
| The deepest | `THREAD_DEPTH_MOST` | `THREAD_DEPTH_MOST` | `uplink.ThreadDepthMost` | `threadDepthMost` |
| Too deep | `Error('too deep: …')` | `Error::Other` | an `error` | `ArgumentError` |
| A message's place | `m.thread, m.parent, m.depth` | `m.thread, m.parent, m.depth` | `m.Thread, m.Parent, m.Depth` | `m.thread, m.parent, m.depth` |
| A thread as a tree | `chat.tree(id)` | `chat.tree(id)` | `chat.Tree(id)` | `chat.tree(id)` |
| A node | `ThreadNode { id, depth, message, children }` | `ThreadNode { id, depth, message, children }` | `uplink.ThreadNode{ID, Depth, Message, Children}` | `ThreadNode(id:, depth:, message:, children:)` |
| Right under it | `chat.children(id)` | `chat.children(id)` | `chat.Children(id)` | `chat.children(id)` |
| How many right under it | `chat.childCount(id)` | `chat.child_count(id)` | `chat.ChildCount(id)` | `chat.childCount(id)` |
| How many under it in all | `chat.replyCount(id)` | `chat.reply_count(id)` | `chat.ReplyCount(id)` | `chat.replyCount(id)` |
| React, take it back | `chat.react(id, emoji), chat.unreact(id, emoji)` | `chat.react(id, emoji)?, chat.unreact(id, emoji)?` | `chat.React(id, emoji), chat.Unreact(id, emoji)` | `chat.react(id, emoji), chat.unreact(id, emoji)` |
| A message's reactions | `chat.reactions(id)`: `{ emoji, count, by, mine }` | `chat.reactions(id)`: `ReactionCount` | `chat.Reactions(id)`: `uplink.ReactionCount` | `chat.reactions(id)`: `ReactionCount` |

## Pins and comments turned off

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Pin, as #1 | `chat.pin(id)` | `chat.pin(id)?` | `chat.Pin(id)` | `chat.pin(id)` |
| Unpin | `chat.unpin(id)` | `chat.unpin(id)?` | `chat.Unpin(id)` | `chat.unpin(id)` |
| The whole list | `chat.setPins(ids)` | `chat.set_pins(&ids)?` | `chat.SetPins(ids)` | `chat.setPins(ids)` |
| The pinned ids, #1 first | `chat.pins` | `chat.pins()` | `chat.Pins()` | `chat.pins` |
| The pinned messages held | `chat.pinned` | `chat.pinned()` | `chat.Pinned()` | `chat.pinned` |
| May I pin? | `chat.mayPin` | `chat.may_pin()` | `chat.MayPin()` | `chat.mayPin` |
| The most pins | `PINS_MOST` | `PINS_MOST` | `uplink.PinsMost` | `pinsMost` |
| A post with comments off | `chat.send(text, { comments: false })` | `chat.send_options(text, &SendOptions { comments_off: true, .. }).await?` | `chat.SendWith(text, uplink.SendOptions{CommentsOff: true})` | `chat.send(text, comments: false)` |
| Turn them on or off | `chat.setComments(id, open)` | `chat.set_comments(id, open)?` | `chat.SetComments(id, open)` | `chat.setComments(id, open: …)` |
| Are they on? | `chat.commentsOpen(id)` | `chat.comments_open(id)` | `chat.CommentsOpen(id)` | `chat.commentsOpen(id)` |
| May I turn them? | `chat.mayTurnComments(id)` | `chat.may_turn_comments(id)` | `chat.MayTurnComments(id)` | `chat.mayTurnComments(id)` |
| Sent with them off | `m.noComments` | `m.no_comments` | `m.NoComments` | `m.noComments` |
| No such message or post | `Error('no such …')` | `Error::Other` | `uplink.ErrNoSuchMessage`, `uplink.ErrNoSuchPost` | `ArgumentError` |

## Events

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| A message | `{ type: 'message', message }` | `ChatEvent::Message(m)` | `uplink.MessageEvent{Message}` | `MessageEvent(message)` |
| Edited | `{ type: 'edited', id, text }` | `ChatEvent::Edited { id, text }` | `uplink.EditedEvent{ID, Text}` | `EditedEvent(id, text)` |
| Deleted | `{ type: 'deleted', id }` | `ChatEvent::Deleted { id }` | `uplink.DeletedEvent{ID}` | `DeletedEvent(id)` |
| Someone is here | `{ type: 'hello', person }` | `ChatEvent::Hello(person)` | `uplink.HelloEvent{Person}` | `HelloEvent(person)` |
| Someone left | `{ type: 'left', id }` | `ChatEvent::Left { id }` | `uplink.LeftEvent{ID}` | `LeftEvent(id)` |
| Typing | `{ type: 'typing', id, on }` | `ChatEvent::Typing { id, on }` | `uplink.TypingEvent{ID, On}` | `TypingEvent(id, on)` |
| A reaction | `{ type: 'reaction', id, from, emoji, on }` | `ChatEvent::Reaction { id, from, emoji, on }` | `uplink.ReactionEvent{ID, From, Emoji, On}` | `ReactionEvent(id, from, emoji, on)` |
| The pins changed | `{ type: 'pins', ids }` | `ChatEvent::Pins(ids)` | `uplink.PinsEvent{IDs}` | `PinsEvent(ids)` |
| Comments turned on or off | `{ type: 'comments', id, open }` | `ChatEvent::Comments { id, open }` | `uplink.CommentsEvent{ID, Open}` | `CommentsEvent(id, open: …)` |
| A newer member list | `{ type: 'members', list }` | `ChatEvent::Members(list)` | `uplink.MembersEvent{List}` | `MembersEvent(list)` |
| A newer roster | `{ type: 'roster', roster }` | `ChatEvent::Roster(roster)` | `uplink.RosterEvent{Roster}` | `RosterEvent(roster)` |
| You were put out | `{ type: 'removed', banned }` | `ChatEvent::Removed { banned }` | `uplink.RemovedEvent{Banned}` | `RemovedEvent(banned)` |
| The connection closed | `{ type: 'closed', code }` | `ChatEvent::Closed { code }` | `uplink.ClosedEvent{Code}` | `ChatClosed(code)` |

## Roles and moderation

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| The roster | `chat.roster` | `chat.roster()` | `chat.Roster()` | `chat.roster` |
| Someone's role | `roster.roleOf(id)` | `roster.role_of(id)` | `roster.RoleOf(id)` | `roster.roleOf(id)` |
| May they? | `roster.can(id, 'chat')` | `roster.can(id, Perm::Chat)` | `roster.Can(id, uplink.PermChat)` | `roster.can(id, Perm.chat)` |
| What writing takes | `permToWrite(inThread)` | `Perm::to_write(in_thread)` | `uplink.PermToWrite(inThread)` | `Perm.toWrite(inThread: …)` |
| A role of your own | `new Role({ id, name, rank, perms })` | `Role::new(id, name, rank, perms)` | `uplink.Role{ID, Name, Rank, Perms}` | `Role(id:, name:, rank:, perms:)` |
| Give a role | `chat.setRole(id, 'moderator')` | `chat.set_role(id, "moderator")?` | `chat.SetRole(id, uplink.RoleModerator)` | `chat.setRole(id, 'moderator')` |
| Name an admin | `chat.grantAdmin(id)` | `chat.grant_admin(id)?` | `chat.GrantAdmin(id)` | `chat.grantAdmin(id)` |
| Ban, unban | `chat.ban(id), chat.unban(id)` | `chat.ban(id)?, chat.unban(id)?` | `chat.Ban(id), chat.Unban(id)` | `chat.ban(id), chat.unban(id)` |
| Remove | `chat.remove(id)` | `chat.remove(id)?` | `chat.Remove(id)` | `chat.remove(id)` |
| Mute in calls | `chat.mute(id, true)` | `chat.mute(id, true)?` | `chat.Mute(id, true)` | `chat.mute(id, on: true)` |
| Change the roster | `chat.updateRoster((r) => …)` | `chat.update_roster(\|r\| …)?` | `chat.UpdateRoster(func(r *uplink.Roster) {…})` | `chat.updateRoster((r) {…})` |
| Say it again | `chat.announceRoster()` | `chat.announce_roster()?` | `chat.AnnounceRoster()` | `chat.announceRoster()` |
| Not allowed | `Error('not allowed: …')` | `Error::NotAllowed` | `uplink.ErrNotAllowed` | `NotAllowed` |

## Members-only spaces

`admin` is a `MembersAdmin`, for a server, in TypeScript alone; the other libraries run the same calls on the chat.

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Open with what was kept | `SpaceChat.open(hub, space, name, { members })` | `SpaceChat::open_with(&hub, space, name, None, Some(members)).await?` | `uplink.OpenChat(ctx, hub, space, name, uplink.WithMembers(m))` | `SpaceChat.open(hub, space, name, members: m)` |
| What was kept, read back | `MembersState.fromJson(j, owner, room)` | `MembersState::from_json(&j, owner, room)` | `uplink.MembersStateFromJSON(j, owner, room)` | `MembersState.fromJson(j, owner, room)` |
| What to keep | `chat.membersState` (`.toJson()`) | `chat.members_state()` | `chat.MembersState()` | `chat.membersState` |
| Let in | `chat.addMember(key), chat.addMembers(keys)` | `chat.add_member(key)?, chat.add_members(keys)?` | `chat.AddMember(key), chat.AddMembers(keys)` | `chat.addMember(key), chat.addMembers(keys)` |
| Put out | `chat.removeMember(id), chat.removeMembers(ids)` | `chat.remove_member(id)?, chat.remove_members(ids)?` | `chat.RemoveMember(id), chat.RemoveMembers(ids)` | `chat.removeMember(id), chat.removeMembers(ids)` |
| History policy | `chat.setHistoryPolicy('fromJoin')` | `chat.set_history_policy(HistoryPolicy::FromJoin)?` | `chat.SetHistoryPolicy(uplink.HistoryPolicy{Kind: "fromJoin"})` | `chat.setHistoryPolicy(HistoryPolicy.fromJoin)` |
| Of the last days | `{ lastDays: 30 }` | `HistoryPolicy::LastDays(30)` | `uplink.HistoryPolicy{Kind: "lastDays", Days: 30}` | `HistoryPolicy.lastDays(30)` |
| A new key now | `chat.rotateKeys()`, `admin.rotate()` | `chat.rotate_keys()?` | `chat.RotateKeys()` | `chat.rotateKeys()` |
| A new key each day | `admin.tick()` | `chat.tick(now, None)?` | `chat.Tick(now, uplink.DayMs)` | `chat.tick(now)` |
| The list | `chat.memberList` | `chat.member_list()` | `chat.MemberList()` | `chat.memberList` |
| The members | `chat.members` | `chat.members()` | `chat.Members()` | `chat.members` |
| The relay checks the list | `chat.relayChecksMembers` | `chat.relay_checks_members()` | `chat.RelayChecksMembers()` | `chat.relayChecksMembers` |
| Invites | `SpaceChat.onInvite(hub, (i) => …)` | `SpaceChat::on_invite(&hub, \|i\| …)` | `uplink.OnInvite(hub, func(i *uplink.Invite) {…})` | `invitesFrom(hub).listen((i) {…})` |
| One invite | `SpaceChat.readInvite(keys, from, payload)` | `SpaceChat::read_invite(&keys, from, payload)` | `uplink.ReadInvite(keys, from, payload)` | `readInvite(keys, from, payload)` |
| From a server | `await MembersAdmin.open({ url, keys, space, state })` | the calls above, on the chat |  |  |

## Push notifications

|  | TypeScript | Rust | Go | Dart |
| --- | --- | --- | --- | --- |
| Register | `await chat.registerPush({ platform, token, wants })` | `chat.register_push(&PushRegistration { … }).await?` | `chat.RegisterPush(ctx, uplink.PushRegistration{…})` | `await chat.registerPush(PushRegistration(…))` |
| The kinds | `'leaderPost', 'replyToMe'` | `PushKind::LeaderPost, PushKind::ReplyToMe` | `uplink.LeaderPost, uplink.ReplyToMe` | `PushKind.leaderPost, PushKind.replyToMe` |
| The platform | `'apns', 'fcm'` | `Platform::Apns, Platform::Fcm` | `"apns", "fcm"` | `'apns', 'fcm'` |
| The space's push keys | `chat.pushKeys` | `chat.push_keys()` | `chat.PushKeys()` | `chat.pushKeys` |
| Open a hint | `openHint(keys, h)` | `push::open_hint_b64(&keys, h)` | `uplink.OpenHintBase64(keys, h)` | `openHintBase64(keys, h)` |
| Show it? | `hintShows(hint, { me, roster, wants })` | `push::hint_shows(&hint, me, &roster, &wants, now)` | `uplink.HintShows(hint, me, roster, wants, now)` | `hintShows(hint, me:, roster:, wants:)` |
| Unregister | `await chat.unregisterPush()` | `chat.unregister_push().await?` | `chat.UnregisterPush(ctx)` | `await chat.unregisterPush()` |
| Signing out | `await unregisterAllPush(hub)` | `push::unregister_all(&hub).await?` | `uplink.UnregisterAllPush(ctx, hub)` | `await unregisterAllPush(hub)` |
| Refused | `Error('the relay refused: …')` | `Error::Refused` | `uplink.ErrRefused` | `HubException` |

---

This page on the web: https://uplinkmessenger.com/docs/sdk/reference/
