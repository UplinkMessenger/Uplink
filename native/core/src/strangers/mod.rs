//! What someone who isn't in the contacts wrote: a sign-in code, a kind of text (a delivery, a bill, a campaign), spam or
//! a scam. The list sorts by it, and Android holds a notification back by it with no Dart running (Core.kt). It is all
//! read here, on the device, and nothing is kept.
mod codes;
mod hush;
mod kinds;
mod scams;
mod signs;
mod spam;

use crate::calls;
use kinds::{KindChoices, TextKind};
use scams::ScamSign;
use spam::{SpamChoices, SpamVerdict, StrangerGuess};

calls! {
    now {
        /// The sign-in code in a text, its digits alone: 4 to 8 of them, or 123-456, in 400 letters at most that speak of
        /// a code. What the Codes section, Android's "Copy 482913" and Ghost Keyboard all go by.
        pub fn sign_in_code(text: &str) -> Option<String> {
            codes::code(text)
        }

        /// What a text from a stranger is about: the first of the kinds that are on to find itself in it.
        pub fn text_kind(text: &str, senders: Vec<&str>, choices: KindChoices) -> Option<TextKind> {
            kinds::kind(text, &senders, &choices)
        }

        /// Whether a text from a stranger is spam, and why.
        pub fn judge_spam(text: &str, senders: Vec<&str>, choices: SpamChoices) -> SpamVerdict {
            spam::judge(text, &senders, &choices)
        }

        /// What a stranger likely is, by their number and their last words.
        pub fn stranger_guess(sender: &str, text: &str) -> StrangerGuess {
            spam::guess(sender, text)
        }

        /// The signs of a scam in a chat's name and what a stranger last wrote in it.
        pub fn scam_signs(name: &str, text: &str) -> Vec<ScamSign> {
            scams::signs(name, text)
        }

        /// Whether Android makes no notification for a text, because the list hides it. `choices` is what
        /// lib/plugins/notify_hush.dart wrote; with none written, or none that can be read, every text is told of.
        pub fn hushes_text(choices: &str, thread: i64, senders: Vec<&str>, group: bool, stranger: bool, text: &str) -> bool {
            hush::hushes(choices, thread, &senders, group, stranger, text)
        }
    }
    aside {
        /// Gets the rules ready before the first text is asked about, so that a list about to be drawn doesn't wait.
        pub fn ready_text_rules() {
            signs::found("");
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn any_text_can_be_read() {
        let bits = [
            "code",
            "verif",
            "482913",
            "123-",
            "12",
            "http://",
            "www.",
            "bit.ly/x",
            ".com",
            "@",
            "+44",
            "é",
            "’",
            "“",
            "\u{200b}",
            "\u{200d}",
            "аррӏе",
            "❤\u{fe0f}",
            "🔥",
            "😍",
            "İ",
            "ß",
            "\0",
            "\n",
            "\u{2028}",
            " ",
            "",
            "won",
            "telegram",
            "$",
            "–",
            "paid for by",
            "-",
            "_",
            "\u{10ffff}",
        ];
        let mut at = 7_u32;
        for _ in 0..20_000 {
            let text: String = std::iter::repeat_with(|| {
                at = at.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
                bits[(at >> 16) as usize % bits.len()]
            })
            .take(9)
            .collect();
            let on = TextKind::ALL.iter().map(|kind| kinds::KindChoice { kind: *kind, words: vec![&text, ""] }).collect();
            codes::code(&text);
            kinds::kind(&text, &[&text], &KindChoices { on, lesser: 1, spam_first: true });
            spam::judge(&text, &[&text], &SpamChoices { always_senders: vec![&text], never_words: vec!["é", ""], ..Default::default() });
            spam::guess(&text, &text);
            scams::signs(&text, &text);
        }
    }
}
