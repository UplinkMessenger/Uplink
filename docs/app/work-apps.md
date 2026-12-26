# Work apps

A link to a Notion page, a Sentry issue, a Vercel deployment, an Expo build, a Linear issue, a Figma file or a GitHub
pull request is drawn as the thing itself, with how it stands now and what can be done to it. So is what those apps'
bots post in Slack. **Settings › Work apps** has the look, the accounts and two switches.

## The two looks

| Look | How it is drawn |
|---|---|
| Ledger (the default) | Each thing is a line; a press opens it where it stands. Two or more posts from bots with nothing between them are one list, with **Needs someone** to see only what nobody has taken |
| Working card | Each thing is a card with everything in view |

Right-click a line or a card (hold it on a phone) to change to the other look from the chat.

With **Redraw bots' posts** off, Slack's own cards are drawn as before. With **Change things from a chat** off, statuses
and people are only shown.

## Accounts

A person can add several accounts of each app. A link is asked for with the account that belongs to its workspace or
team first, then with the others. The account that opened it is named on the card, and changes are made with that one.

| App | What to make | What it can do from a chat |
|---|---|---|
| Notion | A token for one workspace | Change a status or a choice, take a page, comment |
| Sentry | A personal token with `org:read`, `event:read` and `event:write` | Resolve, reopen, take an issue |
| Vercel | An account token | Open the site, deploy again |
| Expo | A personal access token | Install a build, or scan its code |
| Linear | A personal API key | Change the status, take an issue, comment |
| Figma | A token that can read files | See the frame |
| GitHub | Signed in under its [own plugin](github-previews.md) | See it |

- A token is in the device's vault, under the current Uplink account. It goes to its app and nowhere else, and is not
  copied to the person's other devices. Signing out of Uplink empties it.
- The device asks each app itself. What it was told is kept in memory for three minutes and never written to disk.
- Others in the chat see what their own accounts can open. Only the link is in the message.
- A circle's own Notion token ([plugin](../../lib/plugins/notion.dart)) opens its pages for everyone in the circle, in
  the look each person has chosen. A person's own account is asked before it.
- Web pages can't ask these apps. There, a link has the card of any other link.

Expo's tokens are used with the address its own command-line program uses, which Expo does not document. If that
changes, Expo's cards show only what the bot's post says.

## Where it is

| What | Files |
|---|---|
| Which links count | `lib/work/work_link.dart` |
| An app's answers | `lib/work/readers/`, one file an app; `lib/work/work_item.dart` is what each answer becomes |
| Accounts and what is kept | `lib/work/work.dart` |
| A bot's post read as the thing it is about | `lib/work/work_from_card.dart` |
| The looks, runs of posts and Settings | `lib/ui/work/` |

To add an app: a `WorkService`, its links in `WorkLink.parse`, a reader, and its mark
(`python3 tool/icons/company_marks.py --work <the pack>`).

## Tests

`test/work/` and `test/ui/work/`. With `--update-goldens`, `test/ui/work/work_looks_test.dart` writes the screens to
`build/work/`. The apps are answered by the tests; a check against a real account is by hand.
