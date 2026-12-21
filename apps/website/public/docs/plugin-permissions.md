# What a plugin may do

> Permissions, what each one lets a plugin do, and what people are told before they add it.

## Call media

Call tools require `ui.tool`. With `call.sounds`, a speaker can play a short sound for participants with that plugin enabled. Each listener can mute the board. With `call.music`, a plugin sees shared song details and provides queue controls to speakers in circle calls. `call.dj` also offers desktop sharing. Uplink asks before sharing Spotify audio and stops on disable or when you leave. Plugins cannot access the microphone, credentials or audio stream.

## Typing effects

Visual packs request `perm.composer.typing` and `perm.renderer.write`. They list the permitted operations on `window.content`, particles and shake. The optional `perm.theme.read` scope covers the accent color alone. Uplink draws the effects locally. The pack receives no typed characters, drafts or messages. A broader update needs your approval on this device.

A plugin's `permissions` list the capabilities its module uses. Each one a rule uses must be listed (`needs_permission`), and each one listed must be used (`permission_unused`), so the list is always exactly what the plugin does. People see it before they add a plugin, and on its page under **What it reads and keeps**, in lines the app makes from the file itself: never from the developer's own words, and never from anything the Marketplace's server says.

## The permissions, and what people see

| Permission | Needed for | The line people see |
| --- | --- | --- |
| `ui.tool` | an interactive tool | Runs a local tool with only its own fields and buttons. Closing it clears the values. |
| `ui.card` | a message card | Shows a labeled card below matching texts. |
| `write` | a workspace form | Prepares a workspace draft for you to preview and insert. You send it. |
| `sms.read` | message rules, implicit in legacy filters | **Reads texts from numbers not in your contacts**: Their words and who they're from, on this phone, to sort them. Never your contacts' texts, group texts, texts sent with Uplink's encryption, your own, chats on other networks, or circles and spaces. Nothing at all while Uplink can't read your contacts. |
| `sort` | any tab or kind | **Sorts texts into its own tabs and kinds**: They leave Messages for its tab while it's added. Remove it and they're back. Texts with a sign-in code in them are never sorted. |
| `move` | a `move` button | **Moves a conversation when you ask**: Only when you press its button, into its own tabs or back to Messages. |
| `markread` | a `markread` button, or an incoming rule that marks read | **Can mark texts as read**: Only the conversation you press it on, or texts in its own tabs and kinds as they come once you switch that on in its settings. A text marked read loses its notification. |
| `mute` | an incoming rule that silences | **Can silence notifications**: Only texts in its own tabs and kinds, once you switch that on in its settings. Each one's notification is taken away as it comes. |
| `copy` | a `copy` button | **Copies to your clipboard when you ask**: Only when you press its button. |
| `write` | a `write` button | **Writes a reply for you to send**: Only when you press its button. Nothing is sent until you send it. |
| `links` | a `link` button | **Opens example.com in your browser**, with its link's own host: Only when you press its button. The address never changes, and nothing from your texts goes with it. |
| All message plugins |  | **Can't reach the internet**: It has no way to send anything over the internet itself. A button you press can open its page in your browser or copy words to your clipboard. |

Tools also list each location where they appear. Forms and tools have no access to texts. "This phone" is the device it's on: on a computer the first line says "on this computer", and on an iPhone "on this iPhone".

### On a computer or an iPhone

Incoming rules run only on the phone, so on a computer or an iPhone the lines say less:

- The **Can silence notifications** line is left out.
- **Can mark texts as read** is there only for a `markread` button, with the hint "Only the conversation you press it on."
- In what it adds, the lines for incoming rules become one: "On your phone it can also mark read or silence texts as they come; not on this computer." (or "not on this iPhone.")

### What it adds

Under the lines above, the sheet and the plugin's page say what it adds, made from its rules in this order:

- each tab: "A Bills tab in the list";
- each kind: "A kind in the list's filter: Receipts";
- "Choices in a conversation's menu in the list", "A button in a conversation's header" and "Choices in a message's menu", each once where a button is there;
- on a phone, each incoming rule: "Can mark Receipts texts as read as they come, once you switch it on", or "Can silence Parcels texts as they come, once you switch it on";
- "Settings of its own, on its page", where it has settings.

## What people see before they add one

Adding a plugin from the Marketplace asks first, in a sheet drawn from the plugin's own file, checked against its review. For a plugin like Bills:

*Picture of the app: Adding a reviewed plugin from the Marketplace.*

*Picture of the app: Switching on a plugin in development for the first time.*

- A plugin in development shows the same sheet the first time it's switched on, titled **Switch on Bills?**, with **Not reviewed by anyone: switch this on only if you made it.** in place of the review, and **Switch it on** and **Not now**.
- It shows again whenever a reload can do more than was agreed to: a new permission, a new link, a new tab or kind. Until then the plugin stays off.
- An update from the Marketplace that can do more asks first too, showing only what's new: "Update Bills?", "It can now:" and the new lines.
- A plugin loaded from a computer through the API is never switched on unseen: it's switched on only where the phone has agreed to all it can do already, and the phone says it was loaded.

## What no permission allows

Some things no plugin from another developer can do at all, whatever it lists:

- **Change what a message says.** No rule shows other words in a bubble, as Translate does: a stranger's plugin rewriting what someone said could put words in their mouth.
- **Choose a conversation's name**, hide one of its kinds from the start, or see a group.
- **Draw anything of its own**: no buttons above the list, under a message, beside the box, in a call or in Settings. Its buttons go only in [the four places](https://uplinkmessenger.com/docs/plugin-rules/#actions) it's given.
- **Work for a whole circle**, or for a space. A plugin from another developer is for the one device it's added on.
- **Reach the network**, run code, or use regular expressions.
- **Put words from a text in an address**, or open more than one address.
- **Run while the app is closed.** Its incoming rules run on the phone while the app is open.
- **See your contacts' texts, group texts, encrypted texts, your own messages**, chats on other networks, or circles and spaces.

---

This page on the web: https://uplinkmessenger.com/docs/plugin-permissions/
