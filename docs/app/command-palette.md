# Search and automate with Command-K

Open the palette with **⌘K** or **Ctrl K**. Graphite puts the kinds under the search field, and the filters under those once something is typed or a kind is chosen. In the classic menu, choose **Quick filters and saved searches**. The existing shortcuts for people (`@`), spaces (`#`) and commands (`>`) still work.

[Quick filters](images/command-palette-preview.png) · [Live counts](images/command-palette-counts.png) · [Personal tags](images/command-palette-tags.png)

## Narrow a search

Enter a few words, then pick a filter. You can also type a prefix and choose a suggestion with the arrow keys and Enter. Use quotes around a multiword value.

| Filter | Example | What it checks |
| --- | --- | --- |
| From | `from:"Maya Chen"` | Sender or file author. A read phone preview can lack an author. Choose the suggested chat to check the individual messages. |
| In | `in:"Launch plans"` | Conversation or space |
| Tag | `tag:review` | Personal tags on individual results and automatic categories on whole chats |
| Has | `has:image` | File, image or link |
| When | `when:week` | Today, yesterday, this week starting Monday, last 7 days or last 30 days |
| More filters → Network | `on:sms` | SMS, Uplink or a connected network |
| More filters → Status | `is:unread` | Read, unread or draft |

For example, try `launch has:image when:7d`. Each option counts matches with **the other filters** applied, including matches beyond the first 60 displayed. Choosing two values in the same group matches either. Different groups must all match. Select **+** to add another value to a group. Select a chip’s **×** to remove it. With an empty field, Backspace removes the last chip. Esc backs out of a picker.

Use **Edit tags** in the result preview or context menu to add or remove a personal tag. This leaves the conversation’s category and Messages visibility settings alone.

## Save and reuse

Choose **Save search**, name the search and press Enter. Find it in **Saved searches** or type `>` and part of its name. Opening a search reruns it against the current data, including relative dates. For a search with an action, the command opens its controls. Select **Open search** for the results.

To turn a search into a rule, choose **Save and automate** or use **Manage** in Saved searches.

1. Set **When** to **On command**, **When a new match arrives** or **Weekdays at 9 AM**.
2. Choose **Then** to add the personal Review tag, set an in-app reminder for 9 AM the next day, or collect links in TL;DR.
3. Choose **Test run** to review eligible items. **Apply** changes the indicated number of results. Use **Undo last run** to reverse the most recent run in this session. Opening the preview alone changes nothing.
4. To turn on an automatic schedule, select **Enable automation** and confirm. New-arrival rules use message times after activation. Weekday rules check at 9 AM local time or when the app next becomes active that weekday. Changing the trigger or action pauses the rule.

Open **Saved searches → Reminders** or **TL;DR** to return to the original items. The main TL;DR dashboard also links to the collected items. Removing a search stops its rule and leaves completed actions in place.

## Coverage and timing

Global search finds every message that this device keeps of its conversations with friends and of its spaces, and the files sent there. Of the chats that others keep it goes through less: the last message and the draft of each phone conversation, and up to 30 locally available messages of each connected chat. **Search older messages** extends that, while it is lit, to up to 200 cached messages of each connected chat. Local file listings are searched too. **Search this chat** can load up to 300 messages from a phone thread. Tagged phone results and collections can recover older items from the device’s thread cache. A space whose rooms keep nothing is not searched, and what was removed or hidden leaves the results at once.

Saved searches, personal tags, reminders and rule history are local to this device and profile. The app saves the query and filter labels plus opaque item references. It does not copy result bodies into the search library. Automatic rules check recent data while Uplink is active and unlocked, and in friends’ chats and spaces no further back than 30 days. In-app reminders surface on the next active session if the app was closed. Scoped and extended searches run on command. No rule sends a message or marks the source as read.

[The Rust core](../development/rust-core.md) does the finding (native/core/src/search). Where it keeps the messages of friends and spaces in its database, it keeps beside each what a search goes through: the words in small letters, about 128 bytes a message. That goes when the message does, and there is none for a chat that is not kept. Everything else is handed to it while someone searches or a saved search runs on its own, and is let go of after.

## Check performance

[tool/perf/core_bench.dart](../../tool/perf/core_bench.dart) times the search itself, in [the Rust core](../development/rust-core.md): 1,000 mixed rows, and 50,000 messages of 250 chats.
