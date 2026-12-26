//! Sign-in codes.

/// What a text with a code speaks of, each a word of its own: "pin" is in "shipping", and "code" in "barcode".
const WORDS: [&str; 13] =
    ["code", "passcode", "password", "pin", "otp", "one time", "one-time", "2fa", "login", "log in", "sign in", "security", "verif"];

pub fn code(text: &str) -> Option<String> {
    if text.encode_utf16().count() > 400 {
        return None;
    }
    let small = text.to_ascii_lowercase();
    let edge = |b: Option<&u8>| !b.is_some_and(|&b| is_word(b));
    let speaks = |word: &&str| {
        small.match_indices(*word).any(|(at, _)| {
            // Verify, verified, verification.
            edge(small.as_bytes()[..at].last()) && (*word == "verif" || edge(small.as_bytes().get(at + word.len())))
        })
    };
    if WORDS.iter().any(speaks) { digits(text) } else { None }
}

fn is_word(b: u8) -> bool {
    b.is_ascii_alphanumeric() || b == b'_'
}

/// The first number in `text` that is as long as a code and stands alone: not part of a word, a price, a date, a
/// link or a phone number.
fn digits(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    let run = |from: usize| bytes[from..].iter().take_while(|b| b.is_ascii_digit()).count();
    let ends = |at: usize| match bytes.get(at) {
        None => true,
        Some(b'.' | b',') => run(at + 1) == 0,
        Some(&b) => !is_word(b) && b != b'/' && b != b'-',
    };
    let mut at = 0;
    while at < bytes.len() {
        let long = run(at);
        if long == 0 {
            at += 1;
            continue;
        }
        if at == 0 || !(is_word(bytes[at - 1]) || b".,/-".contains(&bytes[at - 1])) {
            let end = at + long;
            if long == 3 && matches!(bytes.get(end), Some(b' ' | b'-')) && run(end + 1) == 3 && ends(end + 4) {
                return Some([&text[at..end], &text[end + 1..end + 4]].concat());
            }
            if (4..=8).contains(&long) && ends(end) {
                return Some(text[at..end].to_owned());
            }
        }
        at += long;
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_code_is_a_number_in_a_text_that_speaks_of_one() {
        for (text, found) in [
            ("Your verification code is 482913. Don't share it with anyone.", Some("482913")),
            ("123-456 is your Example login code", Some("123456")),
            ("Use PIN 9041 to sign in", Some("9041")),
            ("Your code: 482 913", Some("482913")),
            ("YOUR CODE IS 5512", Some("5512")),
            ("Your PIN is 1234.", Some("1234")),
            ("Your one-time passcode is 0042, good for ten minutes", Some("0042")),
            ("Enter 77120934 to finish your log in", Some("77120934")),
            ("Verify your number with 550211", Some("550211")),
            ("OTP: 9921", Some("9921")),
            ("Your PIN-code is 4821", Some("4821")),
            ("Call me at 5551234567 when you land", None),
            ("See you at 7", None),
            ("Your order 48291333 has shipped", None),
            ("Verification code 123456789", None),
            ("Security alert: a sign in from a new phone at 10:42", None),
            ("Password reset: https://example.com/r/12345678", None),
            ("Your login is due 2026-11-14", None),
            ("Use code SAVE20 for 20% off", None),
            ("Security deposit of 1,250.00 received", None),
            ("Your PIN purchase was 1234.56", None),
            ("Your order 482913 is shipping today", None),
            ("Thanks for shopping with us. Receipt 77120", None),
            ("Opinion poll 2024 results are in", None),
            ("Barcode 12345678 was scanned at the depot", None),
            ("my_code 482913", None),
        ] {
            assert_eq!(code(text).as_deref(), found, "{text}");
        }
        assert_eq!(code(&format!("code 4829{}", " so it goes".repeat(40))), None);
    }

    #[test]
    fn a_number_of_its_own_is_a_code_and_part_of_another_is_not() {
        for (text, code) in [
            ("482913", Some("482913")),
            ("is 123-456.", Some("123456")),
            ("123 4567", Some("4567")),
            ("4821, thanks", Some("4821")),
            ("4,821 and 48.2913", None),
            ("555-123-4567", None),
            ("$4821", Some("4821")),
            ("x4821 4821x 4821/2 #4821", Some("4821")),
            ("123456789", None),
            ("café4821", Some("4821")),
        ] {
            assert_eq!(digits(text).as_deref(), code, "{text}");
        }
    }
}
