# Build a plugin

> What a plugin of your own can do, what it is made of, and how it reaches the Marketplace.

A plugin can put a meeting calculator in a call, turn a form into a workspace draft or show delivery details below a text. Each installable plugin is one `.uplinkplugin` file. Try it on your device in Developer mode before submitting it for Marketplace review.

## Start with the portable SDK

Use `uplink-plugin/1` with one module under `rules`. Choose `tool` for a local interactive page, `form` for a draft or `messages` for text rules. You can edit JSON or use the [Dart SDK](https://github.com/UplinkMessenger/uplink-plugin-kit) to build and check the file.

From an Uplink checkout with dependencies installed, create a working meeting calculator.

```
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart init standup standup.json
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart check standup.json
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart build standup.json standup.uplinkplugin
```

Load the file in **Settings › Developer › Plugins in development**, open **Try it**, enter 39 minutes and add one person. Each of the three speakers gets 13 minutes. Copy shows a preview until you enable the tool. See the [tool format](https://uplinkmessenger.com/docs/plugin-format/#tools) for inputs, state and programs.

For trusted Flutter extensions with custom widgets or platform integrations, use the [Flutter SDK](https://github.com/UplinkMessenger/Uplink/tree/main/packages/uplink_plugin_sdk) in a build of the app. Downloaded plugins only run the checked instructions described in the portable format.

## Make a soundboard or music queue

Choose one starter, change the ID and customize the pads or song controls. The two files work independently of the built-in plugins.

```
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart init stagecues stagecues.json --template=sounds
dart packages/uplink_plugin_kit/bin/uplink_plugin.dart init listeningroom listeningroom.json --template=music
```

Download [Stage cues](https://uplinkmessenger.com/docs/examples/stagecues.uplinkplugin) or [Listening room](https://uplinkmessenger.com/docs/examples/listeningroom.uplinkplugin). In **Try it**, sounds play only for you and the music queue uses sample data. For a live circle call each participant enables the same file and an admin approves that version in **Circle settings › Plugins**. Approve the new file after an update.

For publication add your developer username, support address and PNG icon and set `minApp` to `0.14.9`. Run `build source.json yourid.uplinkplugin --submission` with the CLI, then submit the output for review in Plugins or on the [web marketplace](https://uplinkmessenger.com/plugins/).

## Workspace forms

Use `rules.form` to prepare a draft in the open Slack or Discord channel or thread. The form uses only the answers the person enters. Uplink shows the destination and combined text before insertion. Sending is a separate step.

```
{
  "format": "uplink-plugin/1",
  "id": "draftdemo",
  "version": "1.0.0",
  "name": "Example note",
  "tagline": "Preview a note in the current composer",
  "description": "Enter the subject and preview a draft. You choose whether to insert it.",
  "symbol": "pencil",
  "hue": "mint",
  "shelf": "tools",
  "labels": [
    "work"
  ],
  "permissions": [
    "write"
  ],
  "rules": {
    "form": {
      "fields": [
        {
          "id": "subject",
          "label": "Subject",
          "kind": "text"
        }
      ],
      "template": "Subject {subject}"
    }
  }
}
```

## What a text plugin can do

- **Tag texts by their words**: "your bill is ready", "amount due $45.20", a tracking number. A tag can keep what it found, like the amount.
- **Give texts a tab of their own** beside Messages and Codes, or a **kind** in the list's filter that people show or hide.
- **Compute a detail** from a match and display it in a labeled card below a message.
- **Draw its texts' rows**: a value large on the row (the amount, a tracking number), a short caption, a face with a letter and a colour, and a button at the row's end.
- **Add buttons**: lines in a conversation's menu in the list, a button in a conversation's header, lines in a message's menu. A button can say something, copy words to the clipboard, write a reply for you to send, mark the conversation read, move it to one of the plugin's tabs or back to Messages, or open the plugin's own web page.
- **Act as texts come**: mark texts in its own tabs and kinds as read, or take their notification away, but only behind a switch in its settings that starts off.
- **Have settings of its own**: switches, choices, and words the person types (more words for bills, say), shown on its page in Plugins.

## What it can't do

- Programs run locally without network access. A permitted link button can open a single fixed address in your browser.
- It never sees your contacts' texts, group texts, texts sent with Uplink's encryption, your own messages, chats on other networks (Telegram, Signal and the rest), or circles and spaces.
- It never acts on a text with a sign-in code in it. It can tag one, but never sort it into a tab, mark it read or silence it.
- It can't change the words of a message, or who a conversation is from: a row always keeps the conversation's own name.
- It's for you alone, on one device. Plugins from other developers can't be turned on for a whole circle yet.

## Text rules

Use `rules.messages` to match [phrases](https://uplinkmessenger.com/docs/plugin-phrases/) such as `amount due {amount}`. This file needs `sms.read` to match texts and `sort` for a tab.

```
{
  "format": "uplink-plugin/1",
  "id": "mybills",
  "version": "1.0.0",
  "name": "My bills",
  "tagline": "Bills in a tab of their own",
  "description": "Texts that say a bill is ready go to a Bills tab, with the amount on the row.",
  "symbol": "calculator",
  "hue": "amber",
  "shelf": "organise",
  "labels": ["bills"],
  "permissions": ["sms.read", "sort"],
  "rules": {"messages": {
    "tags": [{"tag": "bill", "any": ["your bill is ready", "amount due {amount}"], "detail": {"from": "token"}}],
    "sections": [{"key": "bills", "label": "Bills", "icon": "calculator", "kind": "tab", "takes": {"tagged": ["bill"]}, "row": {"value": "{tag:bill}"}}]
  }}
}
```

Developer mode can load this file as it is. To submit it, it also needs an icon, your username and a help address ([the whole Bills file](https://uplinkmessenger.com/docs/plugin-format/#example) has them).

## Where it runs

- **An Android phone**: everything, as your texts come.
- **A computer paired with an Android phone**: it sorts the phone's texts there too, once it's added on the computer (plugins are added on each device on its own). Marking read and silencing as texts come happen on the phone only.
- **A Mac or Windows PC on its own** can run tools and workspace forms without SMS access.
- **iPhone**: the App Store build excludes installable plugins and developer loading.

## From an idea to the Marketplace

1. **Write it**

   Start from one of the examples below and change it, or write one from nothing with [The plugin file](https://uplinkmessenger.com/docs/plugin-format/) beside you. Any text editor will do.
2. **Try it in Developer mode**

   Load it in **Settings › Developer › Plugins in development** from a file, a link or the clipboard, then try it on a text without waiting for one to come. Change it, press **Reload**, try it again. [Your first plugin](https://uplinkmessenger.com/docs/plugin-quick-start/) walks through it.
3. **Submit it**

   **Settings › Plugins › Submit a plugin**: the plugin, its icon, description and tags, a screenshot or two, and a note for the reviewer. [Submit it to the Marketplace](https://uplinkmessenger.com/docs/plugin-submit/).
4. **Review**

   A person at Uplink reads the whole file, tries it, and approves it, asks for changes or turns it down. **Settings › Plugins › My submissions** shows where it stands, and the app tells you when that changes.
5. **Listed**

   Approved, it's in Discover for everyone with the **Reviewed** mark, under your username. People see what it can do before they add it, and can report it from its page.

## The examples

Five complete files to try in Developer mode.

| Example | What it shows |
| --- | --- |
| [Meeting timer](https://uplinkmessenger.com/docs/examples/roundtable.uplinkplugin) | A local counter, a calculated time per speaker and a copy button in the workspace menu, text composer and call controls. |
| [Example note](https://uplinkmessenger.com/docs/examples/draftdemo.uplinkplugin) | A one-field form that previews a workspace draft. |
| [My Turn](https://uplinkmessenger.com/docs/examples/myturn.uplinkplugin) | A computed waitlist detail below a matching text. |
| [Bills](https://uplinkmessenger.com/docs/examples/bills.uplinkplugin) | An amount found in a text and shown large on its row, a tab and a kind, a setting of the person's own words, and marking receipts read behind a switch. |
| [Parcels](https://uplinkmessenger.com/docs/examples/parcels.uplinkplugin) | Words between words, tracking codes, a choice setting, a reply to send, a link, moving a conversation back to Messages, and silencing behind a switch. |

They're on this site at `https://uplinkmessenger.com/docs/examples/bills.uplinkplugin` and `https://uplinkmessenger.com/docs/examples/parcels.uplinkplugin`, which Developer mode can load as they are, and in the [plugin examples on GitHub](https://github.com/UplinkMessenger/uplink-plugins/tree/main/examples), with a note on each. Their ids, `bills` and `parcels`, can't be submitted: give yours an id of its own.

---

This page on the web: https://uplinkmessenger.com/docs/build-a-plugin/
