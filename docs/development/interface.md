# How a screen is made

Ten rules for every screen, new or touched. They come from Matt (25 December 2026), after [a short video](https://x.com/gkurttech/status/2136014514784989589) on what makes an interface look as if nobody had thought about it.

1. **No coloured left borders.** A stripe down the side of a row or a card says nothing its words don't. A row that has to stand out gets a quiet ground.
2. **Delete extra text.** No line under a title that says the title again, none under a field that says what a field is for, none under a button that says what a button does. A line stays where it says something a person can't see and would act on: what is lost, what it costs, who will see it.
3. **Never nest modals.** One at a time. What a second one would ask is asked in the first, or on its page. Really discarding something is asked where the button is.
4. **Write plain copy.** A title names the thing: *Backups*, not *Sleep well tonight*. A button says what it does: *Upload files*, not *Let's go!*
5. **Critique it, then delete more.** Greetings, counts nobody asked for, filters over a list of five, a second line of details in every row. Take each away and see whether anyone would miss it.
6. **Badges are for exceptions.** *Delayed* is a badge. *On time* on every other row is noise. What is usual is said in the row's own words, or not at all.
7. **No layout shift.** Room is kept for a picture, a count or a late line from the first frame. Nothing moves under a finger.
8. **Make the full row clickable.** Not a small *View* at its end. The row lights up as a whole, and an arrow at its end is enough of a sign.
9. **Study real apps.** Before laying out a page of a kind that exists, see where good apps put things. A total stands beside the button that pays it.
10. **Use one skeleton.** What stands in for a page while it loads has the shape of what will be there, and becomes it. Never one shape, then another, then *Nothing here yet*, then the list. *Nothing here* is said once it is known.

## What goes before them

- A look somebody picked on purpose, such as a space made to look like another app, keeps what makes it that look.
- A name for a screen reader stays, also where the words on the screen go. So does whatever is there for people who can't tell colours apart.
- Words that change need their translations: run `dart run tool/l10n.dart`, and `test/l10n_test.dart` says what is missing.
