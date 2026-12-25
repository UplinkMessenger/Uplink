# Right-click in Uplink

Uplink Flutter client · 16 December 2026

Right-click a specific item to see what you can do with it. Press **Shift+F10** or the **Menu** key on a focused menu target. Use the arrow keys and Enter to choose an action, or Escape to dismiss the menu. On the web, browser text editing stays available in editable fields.

## How the menus work

| Target | What to expect |
| --- | --- |
| [Chatbar](../../lib/ui/chat/composer_box.dart) | Editing commands follow the draft and selection. Format appears for selected text in conversations that interpret markup. Paste uses the same [text and picture handling](../../lib/ui/chat/paste_images.dart) as keyboard paste. |
| Draft controls | Open supported attachment sources, preview or remove a pending attachment, jump to the original message, cancel a reply or edit, or schedule eligible text. Canceling an edit restores the previous draft and selection. Removing an attachment leaves the source file alone. |
| [Messages list](../../lib/ui/chat/conversations.dart) | Search within a chat, change its settings or use the available read, pin, mute, archive and contact actions. A linked chat can open on a specific service. Check the scope shown for Delete. |
| Selected chats and filters | The menu acts on the selected set. Right-clicking a different row offers Add to selection. Codes and Spam have explicit actions. Empty list space offers chat creation and applicable filter actions. |
| [Same person as…](../../lib/ui/chat/merged_chat_ui.dart) | Open a candidate to inspect it. Linking requires the primary action. |
| [Selected message text](../../lib/ui/chat/chat_rows.dart) | Copy the highlighted range. Across messages, leave out actions that would apply to just one sender or message. |
| Links, previews and translations | Use the actual link destination. Choose which wording to copy from a [translation card](../../lib/ui/chat/translated_card.dart). |
| [Media](../../lib/ui/chat/media_menu.dart) | Open or play, copy an image, save, reveal a local file or copy its name where supported. Choosing an action can fetch the full asset. Opening the menu doesn't request it. Captions keep the message menu. |
| [Direct](../../lib/ui/chat/thread.dart), [network](../../lib/ui/inbox/inbox_ui.dart) and [space](../../lib/ui/calls/hangout_screen.dart) messages | Actions depend on the provider, delivery state, permissions and ownership. Touch retains its reaction controls. A failed send cannot receive a new reaction or a reply. |
| Headers, empty chat space and [threads](../../lib/ui/chat/thread_aside.dart) | Search this chat, jump to the latest message or reach settings where available. Thread rows and summaries offer Open thread, Jump to parent and, where writable, Reply in thread. Circle banners and workspace titles reuse their menus. |
| Slack workspace, Discord server or circle name | Choose **[Add TL;DR dashboard](../../lib/ui/spaces/community_dashboard.dart)** for a personal recap. **Sources** picks the channels, Slack DMs or circle spaces to include. **Edit layout** changes the widgets for that community. **Remove TL;DR dashboard** hides the shortcut and keeps both choices for next time. It is also in the menu of the TL;DR row (right-click, or hold on a phone) and under **More** on the dashboard itself. A computer then opens the community's first conversation, as it does without a dashboard. |
| [Search results](../../lib/ui/command_palette/command_preview.dart) and [TL;DR](../../lib/ui/tldr/tldr_dashboard.dart) | Open the result or conversation, jump to a message, copy text, narrow a search, mark read or continue a draft as applicable. |
| [Files](../../lib/files/ui/files_screen.dart) | On the background, change sorting or view and create a folder or upload into the current directory if allowed. On individual transfers, retry or cancel when available. |
| [People](../../lib/ui/people/profile_card.dart) and [calls](../../lib/ui/calls/voice_screen.dart) | Open profile, messaging and participant actions. Device menus on the mic and camera let you pick a device without toggling it. |
| [Chat map](../../lib/ui/chat/chat_rail.dart) and [history](../../lib/ui/shell/nav_history.dart) | Jump to a section, change its bookmark, or fold it into a summary. Tap the summary to expand it. Without an on-device summary, the card quotes the exchange. Right-click Back or Forward to choose a nearby destination. |

## Regression cases from the original review

The observations below describe the client before the menu changes. The [desktop widget tests](../../test/ui/chat/context_menu_desktop_test.dart) exercise these cases with fixture chats and synthetic input.

| Target | Observed before the change | Expected behavior |
| --- | --- | --- |
| **Same person as…** | A single right-click on a mock network candidate linked it to the source chat. No menu opened. | Leave the chats separate. Keep linking on the explicit primary action. If there is a useful secondary action, offer Preview or Open chat. Otherwise ignore the secondary click. |
| **Selected draft text** | Drag-selecting a word worked. Right-click showed no Copy command in the direct chat, network inbox or shared space field in any of the three desktop platform variants. A normal Glacier input offered Copy in all three. | Offer the standard editing commands in every composer. Keep the selection and focus when the menu closes. |
| **Direct message bubble** | Reply and Copy text appeared in the bubble popover. The standard pointer menu did not open. | Use a compact pointer menu on desktop. Keep the bubble popover and its effects for touch. |
| **Failed network message** | A mock network supporting replies and reactions offered both on a failed outgoing message. | Show Copy and any supported recovery actions. Suppress actions that require a message the network has accepted. |
| **Link inside a network message** | Right-click brought up message actions including Copy, with no Copy link command. | Lead with Open link and Copy link address. Keep Copy message separate. |

## Choosing the right target

1. A click inside selected text offers Copy selection first.
2. Otherwise the nearest item handles the click. An embedded link or picture can offer Message actions to get back to the enclosing message.
3. The message owns its remaining area. A background menu applies only to open space.

Use [MenuTarget and showChoices](../../lib/ui/common/menus.dart) to keep pointer placement, keyboard navigation and dismissal consistent. Use a separate secondary callback whenever the primary action or a hold would do work immediately. Keep permission and delivery checks consistent with the [hover bar](../../lib/ui/chat/message_hover_bar.dart). Registered pointer listeners run at [desktop](../../lib/desktop/main.dart) and [web](../../lib/web/app.dart) startup.

## Keep the existing interaction

- [Circles and spaces](../../lib/ui/circles/circle_screen.dart), [rail folders](../../lib/ui/shell/rail_folders.dart), [workspace channels](../../lib/ui/workspace/workspace_pages.dart), inbox filters, Archive and Settings already have useful menus. Preserve role checks, drag behavior and scoped read actions.
- Keep the [Notes editor](https://github.com/UplinkMessenger/notes/blob/main/lib/src/editor/input/gestures.dart) in control of its selection, links and blocks. Keep ordinary search and settings fields on Glacier's editing controls.
- Keep existing menus for [plugin cards](../../lib/ui/plugins_page/plugins_page.dart), themes and resource packs, recordings, paired computers and soundboard items. Skip generic menus on simple toggles, decorative backgrounds, skeletons and one-action buttons.
- Keep account recovery, approvals, payments, call joining, sending and voting on explicit controls. Never perform those actions on secondary click.

## Verification

Run `flutter test --no-pub test/ui/chat/context_menu_desktop_test.dart test/kit/context_menu_test.dart test/ui/common/context_menus_test.dart` for the focused menu checks. The composer cases exercise Flutter’s macOS, Windows and Linux variants on one host.

For a release check, try a real browser, native desktop clients and a live provider. Check edge clicks in split panes, focus after Escape, right-to-left layout, touch holds, swiping and reordering. Verify that opening a menu leaves read state, selection, draft, clipboard and device state alone. Confirm that the web editor retains its native menu and that the Flutter canvas opens only one menu.

Mark unread, cross-network forwarding, per-thread muting and shareable message links remain separate provider features.
