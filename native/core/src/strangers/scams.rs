//! Scams in chats on Telegram and the other networks, from someone who wrote first.
use super::signs::{Of, Signs, found};
use crate::names;

names! {
    /// A sign that a chat with a stranger is a scam, those of the name first. What each is in words is the screens' to
    /// say (lib/inbox/scams.dart).
    pub enum ScamSign {
        /// Names itself Telegram, which only Telegram's own account may.
        Telegram,
        /// Hearts, kisses or roses in the name.
        Hearts,
        /// A name with three emoji or more.
        Dressed,
        /// "Hello dear", "sorry, wrong number".
        Romance,
        Flirt,
        /// A flirty emoji.
        Emoji,
        Invest,
        /// Fake support, or a giveaway.
        Support,
        /// Asks for money or gift cards.
        Money,
        Job,
    }
}

const HEARTS: &str = "❤🧡💛💚💙💜🖤🤍🤎🩷🩵🩶💕💖💗💓💞💘💝❣💌💋👄🫦🌹🥀💐😘😍🥰😻";
const FLIRTY: &str = "😍😘🥰💋🫦🍑🍒🍆💦😈😏💕💖💗💓🌹😻🫕";

pub fn signs(name: &str, text: &str) -> Vec<ScamSign> {
    let shown = found(text);
    let hearts = name.contains(|c| HEARTS.contains(c));
    let shows = |sign: &ScamSign| match sign {
        Telegram => names_itself_telegram(name),
        Hearts => hearts,
        Dressed => !hearts && name.chars().filter(|c| matches!(c, '\u{1f300}'..='\u{1faff}' | '\u{2600}'..='\u{27bf}')).count() >= 3,
        // A heart on fire is a heart, something unseen and a fire.
        Emoji => text.contains(|c| FLIRTY.contains(c)) || text.contains("❤\u{fe0f}\u{200d}🔥"),
        _ => shown.has(Of::Scam(*sign)),
    };
    ScamSign::ALL.iter().copied().filter(shows).collect()
}

fn names_itself_telegram(name: &str) -> bool {
    let bare = name.trim_matches(|c: char| !c.is_ascii_alphanumeric() && c != '_').to_ascii_lowercase();
    let of_theirs = ["support", "team", "security", "premium", "notification", "notifications", "official"];
    match bare.strip_prefix("telegram") {
        Some(rest) => rest.is_empty() || rest.strip_prefix(' ').is_some_and(|rest| of_theirs.contains(&rest)),
        None => bare == "support team" || bare == "security team",
    }
}

use ScamSign::*;

#[rustfmt::skip]
pub const SIGNS: Signs = &[
    (Of::Scam(Romance), &[
        r"(?:hello|hi|hey|good (?:morning|evening))[ ,]+(?:my )?(?:dear|darling|handsome|beautiful|sweetheart)",
        r"how are you (?:my )?dear", r"nice to meet you dear", r"are you single",
        r"looking for (?:a )?(?:serious |long[- ]term )?(?:relationship|partner)",
        r"sorry,? (?:wrong (?:number|person)|i (?:added|messaged) the wrong)",
        r"my (?:friend|cousin) gave me your (?:number|contact)", r"i saw your profile", r"can we be friends",
        r"your (?:profile|photo|picture|pic)s? (?:looks?|is|are) (?:so |really )?(?:great|nice|beautiful|amazing|lovely|cute|stunning)",
        r"caught my (?:attention|eye)",
        r"(?:is|was) (?:that|this) (?:really )?your (?:real )?(?:photo|picture|pic|face)",
        r"your real (?:photo|picture|pic)",
    ]),
    (Of::Scam(Flirt), &[
        r"see your face", r"are you free(?: tonight| now)?", r"i have a surprise", r"(?:what a )?pleasant surprise",
        r"meet (?:someone|a girl|girls|women|singles) (?:close|near) (?:to )?you",
        r"someone (?:close|near) (?:to )?you", r"want to (?:see|meet|chat with|talk to) you", r"hiya",
        r"hey (?:cutie|handsome|sexy|babe|baby|stranger)", r"cutie", r"sexy", r"naughty", r"horny", r"kisses",
        r"hot (?:pics|photos|girls|singles)", r"send (?:me )?(?:a |your )?(?:pic|photo|selfie)s?", r"come over",
        r"bored (?:tonight|at home|and alone)", r"hook ?up", r"nudes?", r"lonely tonight",
        r"looking for (?:fun|a friend|company)", r"can i (?:get to )?know you",
        r"free (?:tonight|this evening|right now)", r"(?:so )?cute",
    ]),
    (Of::Scam(Invest), &[
        r"invest(?:ment|ing)?", r"usdt", r"bitcoin", r"btc", r"ethereum", r"crypto(?:currency)?", r"forex",
        r"trading (?:signals?|mentor|platform|account)", r"guaranteed (?:profit|returns?)",
        r"daily (?:profit|returns?)", r"airdrop", r"mining pool", r"liquidity pool", r"withdraw(?:al)?",
        r"double your",
    ]),
    (Of::Scam(Support), &[
        r"telegram (?:support|team|security|administration)",
        r"your account (?:will be|has been|is) (?:banned|deleted|suspended|restricted|locked)",
        r"verify your (?:account|identity)", r"premium (?:gift|giveaway)", r"claim your (?:prize|gift|reward)",
        r"you(?:'ve| have) won",
    ]),
    (Of::Scam(Money), &[
        r"gift ?cards?", r"steam card", r"cash ?app", r"paypal flip", r"western union", r"moneygram",
        r"send me (?:money|\$)", r"loan offer", r"instant loan", r"sugar (?:daddy|mommy|baby)", r"weekly allowance",
    ]),
    (Of::Scam(Job), &[
        r"work from home", r"earn \$?\d+[k]? (?:a|per) (?:day|hour|week)",
        r"part[- ]time (?:job|work) (?:offer|available)", r"remote job offer", r"no experience (?:needed|required)",
        r"easy money",
    ]),
];
