# Uplink UI review

[Open the decision wizard](audit/ui-decisions.html) to try each design, compare it with the original and record a choice for each area. The answer sheet includes notes and supports Markdown and JSON exports.

Six areas, five alternatives each. **The first option in each table is my recommendation.** Start with the call dock because the current mic icon can give the wrong answer. The message menu is the smallest high-impact layout change. Test those two independently before changing navigation.

These are design judgments from Flutter screen fixtures and source inspection on December 17, 2026. The examples use Graphite on desktop and the phone thread. Links to the repository’s existing screenshots illustrate the surfaces and may show earlier styling. The proposals keep Uplink’s [Phosphor outlines](../packages/uplink_icons/lib/app_icon.dart), its alternate theme treatments, actual service marks and custom circle art.

## 1. Call dock

[The call](../test/shots/19-voice-dark.png) · [Device picker](../test/shots/19-voice-devices-dark.png) · [CallDock and DevicePill](../lib/ui/voice_screen.dart) · [VoiceSession](../lib/voice/voice.dart)

Deafen stops microphone transmission and remembers the prior mute choice. The mic icon reads only `session.muted`, so it can stay open while deafened. The same filled treatment means mic off, headphones off or video on. The adjacent chevrons select devices, which is a different task from toggling them.

| Design | Interaction and iconography | Cost or constraint |
| --- | --- | --- |
| **Linked mute** | Show a slashed mic and slashed headphones together while deafened. Say “Mic off while deafened”. A divider sets each device chevron apart. Keep the red handset separate. | The temporary explanation needs a line. Restore the prior mute choice on “Hear again”. |
| Device mixer | Replace three chevrons with one sliders button. Its panel groups microphone, output and camera, each with its selected device and a checkmark. | Changing a single input takes an extra selection. |
| Labeled controls | Use four evenly spaced controls with state labels such as “Mic off” and “Video on”. Give device selection a text button above. | More height, particularly with translated labels. |
| Audio tray | Put input and output names on separate rows above the dock. Let each name open its picker. Keep a camera picker with Video. | Good for frequent switching, but device names take room from the call. |
| Focus mode | Keep the mic, headphones and Leave visible. Move camera, devices and available sharing tools into More. Surface active video and sharing with direct stop controls. | Saves width in voice calls. Starting video takes another tap. |

**Check** — Deafen from both mic states. The visible icon and spoken state should agree with transmission, and restoring sound should respect the original choice and any moderator lock. Choosing an input must leave mute unchanged. Keep unavailable devices and unsupported call tools out of the menu.

## 2. Message actions

[Held message](../test/shots/2-thread-held-dark.png) · [Popover](../lib/ui/message_popover.dart) · [Thread choices](../lib/ui/thread.dart) · [Reminder provider](../lib/plugins/replies.dart) · [Snooze](../lib/ui/snooze_ui.dart)

In the 412-pixel phone fixture, three consecutive rows use the same bell and “Remind me” prefix. The last time is truncated. Snooze brings the message back pinned in the conversation, so it needs to stay distinguishable from a follow-up reminder.

| Design | Interaction and iconography | Cost or constraint |
| --- | --- | --- |
| **Grouped reminders** | Replace the three rows with one bell, “Remind me” and a chevron. Open the existing times in place, using the Effects back pattern. Put icons before verbs and separate Delete with a rule. | Nine root actions become seven in this fixture. Scheduling adds one tap. |
| Action strip | Put Reply, Copy and Edit in a labeled top row. Show the three times directly beneath a single bell heading, followed by Snooze and Effects. | Preserves one-tap reminders. The strip needs a stacked fallback for long labels. |
| Action grid | Give the six non-destructive commands a two-column grid with large glyphs and short labels. Keep Delete on its own full-width row. | Easier thumb targets, different reading order from a desktop menu. |
| Later tab | Split Message and Later. The latter has the three notification times and a separate “Pin in chat later” action with a clock. | Shortens both lists at the cost of hiding scheduling until selected. |
| Inline times | Keep a vertical menu with an always-visible row of three time buttons below a single bell heading. Use local times and include the day. | Fast for repeat use. Wrap the buttons if dates or text scaling require it. |

**Check** — Try the menu after 5 pm, when the evening option moves to tomorrow. Preserve the provider’s exact timestamps, eligibility and callbacks. Group by action identity, never by translated text. Keep the full reaction picker, role checks, failed-message recovery and existing delete behavior. Test with reminders disabled and another plugin enabled.

## 3. Inbox header

[Desktop sidebar](../test/shots/profile-island-call-dark.png) · [Conversations](../lib/ui/conversations.dart) · [SplitInboxSelector](../lib/ui/inbox_selector.dart) · [Codes](../lib/plugins/codes.dart)

Graphite’s speech bubble, key and funnel have accessible names. Their meanings are less obvious before hover. The key opens one-time codes and the funnel changes what appears in the list. The plus in this header starts a message, while the nearby rail plus has a different scope.

| Design | Interaction and iconography | Cost or constraint |
| --- | --- | --- |
| **Scope title** | Keep the icon-only selector. Change the heading to Messages, Codes or the selected service. Use a square pen for New message and keep the funnel separate. | Preserves the footprint. A first-time visitor still needs to discover the key. |
| Named tabs | Label the bubble and key “Messages” and “Codes”, with the unread count beside Codes. Use the existing service marks for additional accounts. | Clear before activation, but longer translations need more space. |
| Source picker | Make the heading a dropdown with labeled sections, service marks and unread counts. Keep Filter beside Search. | Fits many accounts. Switching takes two steps. |
| Search scope | Embed a key or bubble and the current section in the leading end of Search. Its menu changes both the list and the search scope. | Makes scope explicit but reduces query width. Preserve the typed query on a change. |
| Codes shortcut | Put a dedicated key row with unread count above Recent. Open a Codes subpage with a back arrow. Keep the row even at zero. | Uses one list row. Keep enabled network tabs accessible and never preview a code in this shortcut. |

**Check** — Ask someone to find a sign-in code, return to Messages, then narrow the list. Verify an account-heavy sidebar, arrow-key traversal, context menus, unread counts, persistent filter access and right-to-left order. Selecting a source must never mark it read.

## 4. Composer

[Thread](../test/shots/2-thread-dark.png) · [Shared composer](../lib/ui/composer_box.dart) · [Thread capabilities](../lib/ui/thread.dart)

In the Graphite phone fixture the empty composer has Add, Stickers, Mic and a disabled Send. After the first character, Stickers disappears while Mic and Send remain. Adding media, recording and sending need predictable places across empty and drafted states.

| Design | Interaction and iconography | Cost or constraint |
| --- | --- | --- |
| **Steady send** | Keep Add and Send at fixed ends. Keep the folded sticker and mic in the same order while typing. Give Send emphasis only when ready. | Uses more width for long drafts. Move Stickers into Add first on small screens. |
| One thumb | Show Add and Mic while empty. Replace Mic with Send when ready. Keep recording and stickers accessible from Add. | Gives text the most room. The trailing target changes meaning. |
| Tool row | Give text a full line and place media, stickers, recording and Send on a fixed toolbar below it. | Good for editing long messages, costs one row even for a short reply. |
| Attach tray | Open a labeled photo, file and sticker tray above Add. Keep voice and Send beside the draft. Keep the keyboard and insertion point. | Easier to discover supported media, but the tray covers part of the thread. |
| Voice mode | Switch deliberately between text and a voice recorder with a waveform, cancel and review. Keep the text draft when returning. | A separate review step helps avoid accidental sends but slows short voice notes. |

**Check** — Type, erase, attach a photo and remove it, edit a message, then cancel recording. Keep drafts, keyboard focus, multiline height, scheduled send and plugin actions. Only show supported tools. Keep a checkmark for Save edit and a plane for Send.

## 5. Circle rail

[Open folder](../test/shots/rail-folder-open-dark.png) · [Fixture](../test/rail_folders_test.dart) · [Rail](../lib/ui/nav_rail.dart) · [Faces](../lib/ui/circles/circle_face.dart) · [Folders](../lib/ui/rail_folders.dart)

Night Owls, Book Club and Alpha Testers deliberately share the sparkle in the folder fixture. Color and position carry almost all the distinction until hover. A different glyph, an initial or a name can help without adding permanent text beneath every circle.

| Design | Interaction and iconography | Cost or constraint |
| --- | --- | --- |
| **Local initials** | Offer initials for repeated stock icons on this device. Night Owls becomes NO and Book Club becomes BC. Preserve photos, shared artwork and unread badges. | Needs a fallback for identical initials and scripts without word breaks. |
| Icon choices | Offer a local icon override from the existing circle set, such as a book for Book Club and a flask for Alpha Testers. | Highly recognizable once chosen, requires setup. |
| Name peek | Keep every original icon. On focus or hover show the name, folder and unread count together with a preview of its spaces. Use an explicit preview action on touch. | Keeps the rail narrow, but finding an unfamiliar group still takes exploration. |
| Folder list | Open folders as an anchored list of names, faces and counts. Keep a single aggregate badge on the closed folder. | Helps large folders. Preserve drag targets and keyboard move commands in the list. |
| Circle switcher | Open a searchable list from the rail. Match names across folders and show each path alongside its face. | Best with many circles. An extra control for small accounts. |

**Check** — Find Book Club in grayscale, then move it into a different folder. Preserve custom order, local aliases, aggregate counts, app Home scrolling, individual tooltips and the distinction between focus, selection and unread.

## 6. TL;DR dashboard

[Quiet day](../test/shots/profile-island-call-dark.png) · [Dashboard](../lib/ui/tldr_dashboard.dart) · [Data model](../lib/tldr.dart) · [Populated states](../test/tldr_dashboard_test.dart)

With no activity, the header shows two zeros and the three source rings show six more before “Nothing in the last 24 hours”. With activity, missed messages and unread threads are different units. In the populated example six messages belong to four unread threads.

| Design | Interaction and iconography | Cost or constraint |
| --- | --- | --- |
| **Quiet day** | Show one empty state with a message outline, the 24-hour window and a shortcut to Messages. Bring back source controls when data arrives. | Minimum noise. The layout changes when the first item arrives. |
| Source list | Show Circles, DMs and Chats as simple rows with distinct glyphs. Use “No activity” or a missed count in place of progress rings. | Keeps coverage visible. Repeats an empty label on quiet days. |
| Recent chats | Follow the empty line with older conversations under “Earlier than 24 hours”. Keep those rows outside the daily total. | Useful for resuming work, but needs a separate, privacy-aware recent list. |
| Source details | Show a single sentence for the day and a disclosure listing the three sources. Put counts and filters inside the disclosure. | Preserves access to detail, adds a step for filtering. |
| Reply first | Lead with one unread conversation, a reply action and position in the queue. When empty, offer New message. Show “All caught up” only after actual activity. | Optimizes replies, with less simultaneous overview. |

**Check** — Exercise loading, no activity, activity with everything read, no matches within a filter and a new arrival. Keep distinct wording for each, the dashboard switch, draft retention, explicit mark-read actions and source filters. Never claim all messages were read solely because none were received.
