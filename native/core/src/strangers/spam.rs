//! Spam: a text from a stranger that shows enough signs of it. Never a contact's: whoever asks sees to that.
use super::codes;
use super::signs::{Of, Signs, found};
use crate::text::is_gap;
use crate::{names, wire};

names! {
    /// A sign that a text is spam. What each is in words is the screens' to say (lib/plugins/spam.dart).
    pub enum SpamSign {
        /// A web address.
        Link,
        /// Sent from an email address.
        Email,
        Prize,
        /// Something urgent, suspended or about to expire.
        Pressure,
        Money,
        /// A parcel that is held.
        Delivery,
        Job,
        /// A number outside North America.
        Abroad,
        /// Letters that can't be seen, or another alphabet's standing in for ours.
        Hidden,
        Lonely,
        /// A toll, a ticket or the DMV. A strong sign.
        Toll,
        /// "Reply Y to turn on the link". A strong sign.
        Replyy,
        Shortlink,
        /// "Hi, is this Anna?"
        Opener,
        /// The name of a bank, a carrier or a well-known company.
        Brand,
    }

    /// What a stranger likely is.
    pub enum StrangerGuess { Spam, Business, Person }
}

wire! {
    /// How strict the Spam filter is, and the person's own lists, which come before any sign.
    pub struct SpamChoices<'a> {
        /// The signs that aren't looked for.
        pub off: Vec<SpamSign>,
        /// How many of the rest make a text spam.
        pub signs: u32,
        /// It takes one more where the text has a sign-in code: that often comes with a link and "act immediately".
        pub spare_codes: bool,
        /// And one more from a short code: a company's, whose bills speak of paying and of links.
        pub spare_short_codes: bool,
        /// A strong sign counts as two.
        pub strong_double: bool,
        pub always_words: Vec<&'a str>,
        pub never_words: Vec<&'a str>,
        /// Numbers, addresses or parts of names.
        pub always_senders: Vec<&'a str>,
        pub never_senders: Vec<&'a str>,
    }

    /// Whether a text is spam, and why.
    pub struct SpamVerdict {
        pub spam: bool,
        /// Those it shows. None were looked for where one of the person's lists decided.
        pub signs: Vec<SpamSign>,
        /// How many it would take.
        pub needed: u32,
        /// The word on the person's list that made it spam.
        pub word: Option<String>,
        /// Its sender is on the person's list of spam.
        pub sender: bool,
    }
}

impl Default for SpamChoices<'_> {
    /// As the app ships.
    fn default() -> Self {
        Self {
            off: vec![],
            signs: 2,
            spare_codes: true,
            spare_short_codes: true,
            strong_double: true,
            always_words: vec![],
            never_words: vec![],
            always_senders: vec![],
            never_senders: vec![],
        }
    }
}

pub fn judge(text: &str, senders: &[&str], choices: &SpamChoices) -> SpamVerdict {
    let mut verdict = SpamVerdict { spam: false, signs: vec![], needed: 0, word: None, sender: false };
    let shown = found(text);
    if listed(senders, &choices.never_senders) || shown.first_word(&choices.never_words).is_some() {
        return verdict;
    }
    verdict.sender = listed(senders, &choices.always_senders);
    if !verdict.sender {
        verdict.word = shown.first_word(&choices.always_words).map(str::to_owned);
    }
    if verdict.sender || verdict.word.is_some() {
        verdict.spam = true;
        return verdict;
    }
    let short = senders.iter().any(|sender| is_short(sender));
    let shows = |sign: &SpamSign| match sign {
        SpamSign::Email => senders.iter().any(|sender| sender.contains('@')),
        SpamSign::Abroad => senders.iter().any(|sender| is_abroad(sender)),
        // A company that names itself from its own short code is that company.
        SpamSign::Brand if short => false,
        SpamSign::Link => shown.has(Of::Spam(*sign)) || has_address(text),
        SpamSign::Hidden => has_hidden(text),
        _ => shown.has(Of::Spam(*sign)),
    };
    verdict.signs = SpamSign::ALL.iter().copied().filter(|sign| !choices.off.contains(sign) && shows(sign)).collect();
    let weight = |sign: &SpamSign| if choices.strong_double && matches!(sign, SpamSign::Toll | SpamSign::Replyy) { 2 } else { 1 };
    let spared = [choices.spare_codes && codes::code(text).is_some(), choices.spare_short_codes && short];
    verdict.needed = choices.signs + spared.map(u32::from).iter().sum::<u32>();
    verdict.spam = verdict.signs.iter().map(weight).sum::<u32>() >= verdict.needed;
    verdict
}

pub fn guess(sender: &str, text: &str) -> StrangerGuess {
    if judge(text, &[sender], &SpamChoices::default()).spam {
        StrangerGuess::Spam
    } else if sender.contains('@') || (1..=6).contains(&digits(sender).len()) || found(text).has(Of::Business) {
        StrangerGuess::Business
    } else {
        StrangerGuess::Person
    }
}

fn digits(sender: &str) -> String {
    sender.chars().filter(char::is_ascii_digit).collect()
}

/// Four to six digits, as a company registers with the carriers.
fn is_short(sender: &str) -> bool {
    let bare: String = sender.chars().filter(|&c| c != '-' && !is_gap(c)).collect();
    (4..=6).contains(&bare.len()) && bare.bytes().all(|b| b.is_ascii_digit())
}

fn is_abroad(sender: &str) -> bool {
    matches!(sender.as_bytes(), [b'+', first, ..] if first.is_ascii_digit() && *first != b'1')
}

/// Whether there is a web address that says it is one, though it may be stuck to the word before.
fn has_address(text: &str) -> bool {
    let text = text.to_ascii_lowercase();
    ["http://", "https://", "www."].iter().any(|start| text.split(start).skip(1).any(|rest| rest.starts_with(|c| !is_gap(c))))
}

/// Whether there is a letter that can't be seen, or one of another alphabet beside one of ours.
fn has_hidden(text: &str) -> bool {
    let poses = |c| matches!(c, '\u{391}'..='\u{3c9}' | '\u{400}'..='\u{4ff}' | '\u{13a0}'..='\u{13ff}' | '\u{a640}'..='\u{a69f}');
    text.contains(|c| matches!(c, '\u{200b}'..='\u{200d}' | '\u{2060}' | '\u{feff}'))
        || text.chars().zip(text.chars().skip(1)).any(|(a, b)| poses(a) && b.is_ascii_alphabetic() || a.is_ascii_alphabetic() && poses(b))
}

/// Whether one of `senders` is on a list: a number by its last ten digits, anything else by what is in it.
fn listed(senders: &[&str], list: &[&str]) -> bool {
    let last = |number: &str| number[number.len().saturating_sub(10)..].to_owned();
    list.iter().any(|want| {
        let number = digits(want);
        senders.iter().any(|sender| {
            let have = digits(sender);
            if number.len() >= 4 && have.len() >= 4 { last(&number) == last(&have) } else { sender.to_lowercase().contains(&want.to_lowercase()) }
        })
    })
}

#[rustfmt::skip]
pub const SIGNS: Signs = &[
    (Of::Spam(SpamSign::Prize), &[
        r"you(?:'ve| have)? won", r"winner", r"prize", r"lottery", r"jackpot", r"gift ?cards?", r"free gift",
        r"congratulations", r"been selected", r"claim (?:your|now|it|here)",
    ]),
    (Of::Spam(SpamSign::Pressure), &[
        r"urgently", r"immediately", r"act now", r"final notice", r"last chance", r"expires? (?:today|tonight|soon)",
        r"within \d+ ?(?:hours|hrs|hour|h)", r"suspended", r"suspension", r"locked", r"restricted", r"deactivated",
        r"unusual activity", r"suspicious activity",
        r"(?:verify|confirm|update) your (?:account|identity|information|details|payment|billing)", r"unpaid",
        r"overdue", r"outstanding balance", r"late fees?", r"pay now", r"penalt(?:y|ies)",
        r"avoid (?:additional |further |late )?(?:fees|charges|penalties|suspension)",
        r"(?:account|service) (?:has been|will be) (?:closed|terminated|cancell?ed|disabled)",
    ]),
    (Of::Spam(SpamSign::Money), &[
        r"loans?", r"pre-?approved", r"debt relief", r"crypto", r"bitcoin", r"investments?", r"investing",
        r"earn \$?\d[\d,]*", r"\$\d[\d,]* (?:a|per|each|every) (?:day|week)", r"work from home", r"cash prize",
        r"refund (?:is |of \S+ is )?(?:pending|waiting|available|ready)", r"tax refund",
        r"(?:pay|send|payment|paid) (?:via|through|with|by|using) (?:zelle|venmo|cash ?app|gift ?cards?|bitcoin|crypto|usdt)",
        r"usdt", r"trading (?:platform|signals?|mentor)", r"guaranteed (?:returns?|profits?)",
    ]),
    (Of::Spam(SpamSign::Delivery), &[
        r"(?:package|parcel|shipment|delivery)[^a-z0-9\n](?:.{0,58}[^a-z0-9\n])?(?:undeliverable|failed|on hold|held|rescheduled?|incomplete|incorrect|customs fees?|redelivery)",
        r"(?:could ?n[o']t|can ?not|can't|unable to|failed to) (?:be )?deliver(?:ed)?",
    ]),
    (Of::Spam(SpamSign::Job), &[
        r"part-?time (?:remote |online )?(?:job|jobs|work|position|positions|opportunity|assistants?)",
        r"remote (?:online )?(?:job|work|position|opportunity)", r"recruit(?:er|ing|ment)", r"online partners",
        r"(?:resume|rEsumE) (?:has|have) been recommended",
        r"earn \$?\d{2,}[\d,]*(?:\s*[-D]\s*\$?\d+)?\s*(?:usd|dollars|a day|per day|daily)",
    ]),
    (Of::Spam(SpamSign::Lonely), &[
        r"lonely", r"hotties", r"singles near", r"local (?:girls|women|singles)", r"meet ?up tonight",
        r"instant meetup", r"premium connections", r"exclusive circle", r"discreet", r"companionship",
        r"distinguished gentlemen", r"social engagement services",
    ]),
    (Of::Spam(SpamSign::Toll), &[
        r"(?:unpaid|outstanding|overdue|pending) tolls?",
        r"toll (?:services?|balance|bill|charges?|violations?|notice|fees?|payment)", r"e-?z ?pass", r"sunpass",
        r"fastrak", r"peach ?pass", r"txtag", r"i-?pass", r"the toll roads", r"(?:dmv|department of motor vehicles)",
        r"traffic (?:violations?|tickets?|citations?)", r"parking (?:violations?|tickets?|citations?|fines?)",
        r"(?:driving|driver.?s)? ?(?:licen[cs]e|registration) (?:suspension|will be suspended|has been suspended)",
    ]),
    (Of::Spam(SpamSign::Opener), &[
        r"wrong number", r"sorry to (?:bother|disturb) you", r"(?:did|do) you (?:still )?remember me",
        r"i got your (?:number|contact) from", r"is this (?:still )?(?:mr|ms|mrs|miss|dr)",
    ]),
    (Of::Spam(SpamSign::Brand), &[
        r"amazon", r"apple ?(?:id|pay|support)", r"icloud", r"paypal", r"usps", r"fedex", r"ups", r"dhl",
        r"wells ?fargo", r"chase (?:bank|card|alert|fraud)", r"bank of america", r"citi ?bank", r"capital one",
        r"netflix", r"irs", r"social security", r"medicare", r"venmo", r"zelle", r"cash ?app", r"coinbase",
        r"binance", r"geek squad", r"norton", r"mcafee", r"microsoft", r"walmart", r"costco", r"best ?buy",
        r"verizon", r"at&t", r"t-?mobile", r"comcast", r"xfinity", r"spectrum",
    ]),
];

/// Those that begin or end otherwise than as a word does.
#[rustfmt::skip]
pub const ANYWHERE: Signs = &[
    (Of::Spam(SpamSign::Link), &[
        // A name with one of these ends, which isn't the end of an email address nor goes on as another name.
        r"(?:^|[^@a-z0-9_.-])[a-z0-9-]{2,}\.(?:com|net|org|info|biz|xyz|top|click|link|online|site|shop|store|vip|icu|buzz|club|win|live|ly|cc|co|io|me|app)(?:$|[^a-z0-9_.-]|\.(?:$|[^a-z]))",
    ]),
    // Not of urgent care.
    (Of::Spam(SpamSign::Pressure), &[r"(?:^|[^a-z0-9])urgent(?:$|[^a-z0-9 ]| (?:$|[^c]|c(?:$|[^a])|ca(?:$|[^r])|car(?:$|[^e])))"]),
    (Of::Spam(SpamSign::Replyy), &[
        r#"(?:^|[^a-z0-9])(?:reply (?:with )?"?(?:y|yes|1)"?,? (?:and|then|to)? ?(?:re-?open|exit|return|activate|get|enable|open|click))"#,
        r"(?:^|[^a-z0-9])(?:(?:activate|enable) the (?:link|url))",
        r"(?:^|[^a-z0-9])(?:(?:copy|paste) (?:the|this) (?:link|url|address) (?:in|into|to) (?:your )?(?:browser|safari|chrome))",
        r"(?:^|[^a-z0-9])(?:(?:link|url) (?:is|was) (?:not|in)active)",
    ]),
    (Of::Spam(SpamSign::Shortlink), &[
        r"(?:^|[^a-z0-9_.])(?:bit\.ly|tinyurl\.com|t\.co|is\.gd|rb\.gy|cutt\.ly|tiny\.cc|ow\.ly|shorturl\.at|s\.id|t\.ly|rebrand\.ly|bl\.ink|qrco\.de|v\.gd|shorturl\.gg|u\.to|t2m\.io|2no\.co)/",
    ]),
    (Of::Spam(SpamSign::Opener), &[
        r"^[^a-z0-9_]*(?:hi|hello|hey|hiya|good (?:morning|afternoon|evening))[^a-z0-9_][^a-z]{0,11}(?:is this|are you|it'?s been|how are you|how have you been|long time)",
    ]),
    (Of::Business, &[
        r"(?:^|[^a-z])(?:reply stop|txt stop|text stop|opt[ -]out|unsubscribe|msg&data|msg & data|your order|your account)(?:$|[^a-z])",
        r"(?:^|[^a-z])(?:appointment|customer|we're|our team|llc|inc\.?)(?:$|[^a-z])",
    ]),
];
