# Follow this topic

## Try Friday’s show

1. On an earlier direct message you sent, such as “East gate at 7 PM”, open the message menu and choose **Follow this topic**. Give it a private name such as “Friday’s show”. A Chat Map section offers the action on its opening message. A local call transcript offers a bookmark beside each line.
2. When a later message says “North gate at 8:15 PM”, look for **1 possible change** in **TL;DR**. On a phone, look for **Followed topics** under the Messages search field. **Find** also opens the list. Opening the topic leaves unread counts alone.
3. Compare the earlier and later quotes, including their source and time. **Open original** enters a chat as usual or opens the recording at the exact moment. **Dismiss** hides this revision of a suggestion. **Add to timeline** saves a related message without confirming a correction. You can also add a source manually and choose **Compare** on two saved messages.
4. **Confirm change** saves the suggested correction and the comparison together. Check the wording first. If the new time is only a proposal, leave it unconfirmed.
5. Choose **Draft update** for the intended recipient and network. Earlier outgoing direct messages in this topic are the possible destinations. The app does not infer who knows the new plan.
6. Type only the correction, such as “Meet at the north gate at 8:15 PM.” Review those words, the account and the destination. Open the draft to review it in that network’s composer. Only the normal send action sends a message.

## What gets suggested

Suggestions start when you follow a topic. **Pause suggestions** stops matching for that topic. **Resume suggestions** checks again. While the app is active, changes to messages, recordings and transcripts trigger new checks. The desktop uses its local phone cache. Matching does not fetch histories from linked services, request a recording or start transcription.

The device compares the topic name and the words in available saved sources with the latest 100 available messages per eligible chat, including Uplink spaces, and lines in saved transcripts. The list shows up to 12 suggestions per topic, with possible changes first. A correction is compared to the confirmed plan when available. Questions, tentative plans and messages predating the comparison source can appear as context. Edits to saved sources are flagged separately. Use **Mark edit reviewed** to acknowledge the current wording.

Matching is heuristic. It recognizes shared words, times, dates, some places such as gates and numbered rooms, and changes such as cancellation. Most rules for changes use English phrasing. It can miss related messages and suggest unrelated ones. The device never accepts a change on your behalf.

## What this version keeps

Topic names, source references, the pause setting and up to 200 dismissed revision fingerprints live in local app preferences under an account-specific key. A reference includes a provider, account scope, conversation, message or recording range, time and revision fingerprint. The saved confirmation identifies a pair of revisions. The topic store has no copies of quotes, transcript lines, summaries or draft text. Unsaved suggestions are references in memory only. Removing the last reference removes the topic.

An unavailable source leaves a gap. An edit requires a fresh confirmation. The comparison and the separately selected outgoing message are checked again before the composer opens and before sending. Opening a merged message resolves its original provider. A newer incoming message on another network cannot redirect the draft.

## Limits

- One device and one confirmed pair per topic. Flags appear in the app. There are no background notifications.
- Saved Uplink text lookup covers the latest 1,500 messages in each selected conversation. A source can become available again after opening its chat. Muted, blocked, archived and unavailable chats are excluded.
- Linked sources must still be visible and held by an adapter with an account identifier and suitable access information. Telegram excludes protected, secret and disappearing messages. Matrix requires a joined room and readable message. Eligible workspaces check access. Linked thread replies are excluded.
- Signal and WhatsApp helpers mark eligible ordinary text when expiry and view-once status are known. Old caches and helpers without that information are excluded, except for locally authored direct Signal texts. WhatsApp history imports are excluded. New helper builds must reach the device for the additional coverage.
- Phone numbers can fall back to another transport. Drafts from Uplink conversations therefore require a username. Updates stay separate from ordinary saved text drafts.
- Paid and restricted rooms have additional access checks. A transcript requires a kept local recording and an available channel. Speakers are identified by display name, so transcripts are excluded while the voice block list is nonempty.

## Checks

The feature tests in [followed_topics_test.dart](../../test/topics/followed_topics_test.dart) use in-memory networks, a simulated phone and a temporary local recording. The widget tests save comparison screenshots under `build/topics/`. The desktop pairing test checks cache-only reads. Adapter and helper tests cover which sources can be used.
