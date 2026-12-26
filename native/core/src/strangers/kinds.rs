//! Kinds of text: what one from a stranger is about, so that the list can show or hide each.
use super::signs::{Of, Signs, found};
use super::spam::{self, SpamChoices};
use crate::{names, wire};

names! {
    /// What a text from a stranger is about, in the order they are asked.
    pub enum TextKind { Debt, Political, Sales, Scams, Reminders, Food, Deliveries, Appointments, Notices }
}

wire! {
    /// Which kinds texts are sorted into, and how readily.
    pub struct KindChoices<'a> {
        /// The kinds that are on.
        pub on: Vec<KindChoice<'a>>,
        /// How many lesser signs do for a sure one; 0 where none do.
        pub lesser: u32,
        /// A text that looks like spam isn't a delivery, a bill or the like, so that "your parcel is held, pay the fee"
        /// doesn't pass for one.
        pub spam_first: bool,
    }
    /// A kind that is on.
    pub struct KindChoice<'a> {
        pub kind: TextKind,
        /// The person's own words for it, each as good as a sure sign.
        pub words: Vec<&'a str>,
    }
}

pub fn kind(text: &str, senders: &[&str], choices: &KindChoices) -> Option<TextKind> {
    let signs = found(text);
    let spam = std::cell::LazyCell::new(|| spam::judge(text, senders, &SpamChoices::default()).spam);
    let takes = |choice: &&KindChoice| {
        (signs.has(Of::Sure(choice.kind))
            || signs.first_word(&choice.words).is_some()
            || (choices.lesser > 0 && signs.count(Of::Lesser(choice.kind)) >= choices.lesser as usize))
            && !(choices.spam_first && gives_way(choice.kind) && *spam)
    };
    choices.on.iter().find(takes).map(|choice| choice.kind)
}

/// Whether a text that looks like spam isn't this kind: the kinds a scam dresses up as.
fn gives_way(kind: TextKind) -> bool {
    use TextKind::*;
    matches!(kind, Debt | Reminders | Food | Deliveries | Appointments | Notices)
}

use TextKind::*;

#[rustfmt::skip]
pub const SIGNS: Signs = &[
    (Of::Sure(Debt), &[
        r"(?:attempt|trying) to collect a debt", r"debt collector",
        r"collections? (?:agency|department|account|notice)",
        r"(?:placed|referred|sent|assigned) (?:in|into|to|for) collections?",
        r"settle (?:your|this|the) (?:debt|balance|account)",
        r"(?:resolve|settle) (?:your|this) (?:outstanding )?(?:debt|balance)",
        r"reported to (?:the )?credit bureaus?", r"debt (?:relief|consolidation|settlement|help|resolution)",
        r"(?:pds|national|freedom|accredited) debt", r"financial hardship", r"(?:an )?option tied to the amount",
    ]),
    (Of::Lesser(Debt), &[
        r"past due", r"delinquent", r"outstanding balance", r"collections?", r"creditor", r"settlement offer",
        r"credit (?:report|score|bureau)",
    ]),
    (Of::Sure(Political), &[
        r"paid for by", r"election day", r"(?:mail-?in|absentee|your) ballots?",
        r"polls? (?:open|close|are open|location)", r"chip in",
        r"(?:vote|voting) (?:early|yes on|no on|by mail|in person)", r"(?:register(?:ed)?|make a plan) to vote",
        r"(?:democrats?|republicans?|gop|dnc|rnc|maga)",
        r"(?:presidential|senate|congressional|gubernatorial|midterm|primary) (?:race|election|campaign)",
        r"(?:local|important|community) issues?", r"issues? (?:survey|poll)", r"research-?polls?",
        r"gauging (?:views|opinions)", r"campaign updates", r"residents (?:across|of) (?:our|the|your)",
        r"(?:tell|urge|ask|call on|contact|write to|email|call) (?:congress|your (?:senators?|representatives?|reps?|congress(?:man|woman|person)?|lawmakers?|legislators?|elected officials?))",
        r"(?:take action|make your voice heard|add your (?:name|voice))",
    ]),
    (Of::Lesser(Political), &[
        r"vote", r"election", r"campaign", r"candidates?", r"donat(?:e|ion|ions)", r"congress(?:man|woman)?",
        r"senators?", r"governor", r"president", r"petition", r"rally", r"endorse", r"where you stand on",
    ]),
    (Of::Sure(Sales), &[
        r"(?:we(?:'| a)re|we have a crew|our crew is|we will be) (?:working |out )?in your (?:area|neighbou?rhood)",
        r"tree (?:trimmings?|removals?|services?|cutting|work|projects?|care)", r"(?:local )?arborists?",
        r"gutters? (?:cleaning|guards?|replacement|install)",
        r"(?:buy|buying|purchase|purchasing) your (?:house|home|property|land)",
        r"(?:traditional listing|direct sale)",
        r"(?:cash|an offer|a cash offer) (?:for|on) your (?:house|home|property|land)",
        r"(?:interested in|thought about|considering) selling (?:your )?(?:house|home|property|land)?",
        r"we buy (?:houses|homes|property)", r"roof(?:ing)? (?:inspections?|replacement|repairs?|estimates?)",
        r"no-?cost (?:roof |home )?(?:inspections?|estimates?|quotes?)",
        r"(?:kitchen|bathroom|shower|home) (?:& |and )?(?:bathroom )?remodels?",
        r"(?:health |life |auto |car |home )?insurance (?:quotes?|plans?)",
        r"(?:want|like|need|interested in) (?:a |some )?(?:free )?quotes?",
        r"(?:send|get) you (?:a few |some |a )?(?:free )?quotes?", r"pre-?approved (?:for )?\$?\d",
        r"(?:tickets are )?selling fast", r"eligible to add", r"solar (?:panels?|savings|consultation|program)",
        r"(?:pressure|power) washing", r"(?:attic |home |spray foam )?insulation",
        r"gutter (?:service|work|repair)s?",
        r"(?:hvac|furnace|ac|a/c|heat pump|water heater) (?:tune-?up|service|install(?:ation)?|replacement|quote)s?",
        r"free .{0,60}quote", r"(?:lawn|landscaping|yard) (?:care|service|services|maintenance)", r"pest control",
        r"window (?:cleaning|replacement)", r"driveway (?:sealing|paving|repair)",
        r"free (?:estimate|estimates|quote|quotes|inspection|consultation)", r"promo code",
        r"(?:health|ppo|medical|dental) (?:plans?|options?|insurance|coverage)",
        r"(?:low(?:er)?|no) (?:monthly|deductibles?|copays?|premiums?)", r"(?:price|cost) estimate",
        r"(?:simple|quick|few|free) quotes?", r"(?:pricing|quotes?) for", r"compar(?:e|ing) (?:options|plans|terms)",
        r"(?:access|get|qualify for|borrow) up to \$?[\d,.]+k?", r"new low rates", r"\$[\d,]+ for \$?\d+/mo",
        r"(?:get you )?featured in", r"(?:pr|media) (?:consultant|researcher|agency|feature)", r"editors are looking",
        r"(?:a |new |fresh )+website", r"(?:make|build) (?:you )?(?:one|it) (?:live )?for free", r"last chance",
        r"walk-?in or book", r"(?:usa today|business insider|forbes|yahoo finance) feature", r"online reputation",
        r"better value when", r"don'?t miss out", r"free trial", r"save up to", r"keep you in the loop",
        r"(?:events|specials),? (?:and|&) ", r"(?:sale|offer) ends", r"\d+% off", r"shop now",
    ]),
    (Of::Lesser(Sales), &[
        r"neighbou?rhood", r"your (?:home|house|property)", r"special offer", r"limited time", r"discounts?",
        r"deals?", r"(?:reply|text|txt) ?stop|stop ?to ?(?:end|opt|quit|cancel|unsubscribe)|unsubscribe|opt[ -]?out",
        r"book (?:now|today)", r"\$\d+(?:\.\d\d)?/mo", r"quotes?",
    ]),
    (Of::Sure(Scams), &[
        r"years old and (?:still )?single", r"long time no see", r"(?:i )?sent you (?:the )?pictures from",
        r"one day we.ll meet", r"(?:largest|exclusive) private club", r"beautiful women",
        r"(?:part-?time|work-?from-?home|remote|outside sales) (?:role|job|position|opportunity)",
        r"(?:we'?re|we are) hiring", r"(?:technical )?recruiter with", r"(?:virtual|online) interview",
        r"(?:your )?(?:resume|rEsumE) (?:for|was|has been) (?:\S+ ){0,6}?reviewed", r"available to travel anytime",
    ]),
    (Of::Lesser(Scams), &[
       
    ]),
    (Of::Sure(Reminders), &[
        r"payment (?:is )?(?:due|reminder|scheduled|received|confirmation)",
        r"(?:amount|balance|minimum payment) due",
        r"due (?:on|by) (?:\d|jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|mon|tue|wed|thu|fri|sat|sun|today|tomorrow)",
        r"autopay", r"(?:your )?(?:bill|statement) is (?:ready|available|due)",
        r"(?:rent|premium|invoice|bill) (?:is )?due", r"(?:past[- ]due|unpaid) (?:bill|balance|payment|amount)",
        r"(?:issues?|problems?|trouble) collecting (?:your )?payment", r"(?:scheduled for |service )interruption",
    ]),
    (Of::Lesser(Reminders), &[
        r"bill", r"statement", r"payment", r"past due", r"balance", r"account ending", r"pay (?:now|online|here)",
    ]),
    (Of::Sure(Food), &[
       
        r"door-?dash|uber ?eats|grubhub|postmates|instacart|seamless|caviar|gopuff|deliveroo|just ?eat|skip ?the ?dishes|waitr|favor delivery|shipt",
        r"(?:your )?dasher",
        r"(?:your )?(?:food|meal|takeout|take-out|groceries|grocery order|pizza) (?:is|has|will be|was) (?:here|on (?:its|the) way|ready|arriving|being prepared|delivered|picked up|out for delivery)",
        r"(?:restaurant|kitchen) (?:is preparing|has (?:started|accepted)|confirmed) your order",
        r"(?:your )?(?:driver|courier|shopper) (?:is|has) (?:on (?:the|their) way|arriving|arrived|picked up|nearby|outside|here|almost there)",
        r"(?:leave|left) (?:it |your order |the food )?at (?:the|your) door", r"order (?:is )?ready for pick-?up",
        r"dropped off your .{0,30}(?:groceries|order|food)",
    ]),
    (Of::Lesser(Food), &[
        r"order", r"food", r"restaurant", r"driver", r"pick(?:ed)?-?up", r"tip", r"eta", r"minutes? away", r"meal",
        r"groceries",
    ]),
    (Of::Sure(Deliveries), &[
        r"out for delivery", r"(?:has been|was|is|were|should be) delivered", r"delivered today",
        r"(?:order|package|parcel|delivery) (?:was|has been) (?:dropped off|left)",
        r"(?:has |have )?(?:shipped|been shipped)", r"tracking (?:number|#|no\.?|id|info|information|link|update)",
        r"track your (?:package|order|shipment|parcel|delivery)",
        r"(?:package|parcel|order|shipment) (?:is )?(?:on its way|arriving|arrives|will arrive|delayed)",
        r"arriving (?:today|tomorrow|by)", r"expected (?:delivery|arrival)",
    ]),
    (Of::Lesser(Deliveries), &[
        r"order", r"package", r"parcel", r"shipment", r"delivery", r"arriv(?:e|ing|al)",
        r"ups|fedex|usps|dhl|amazon|ontrac|lasership|dasher",
    ]),
    (Of::Sure(Appointments), &[
        r"appointments? (?:reminder|confirmed|confirmation|is (?:on|at|scheduled|tomorrow|today)|on|at|for|with)",
        r"reply (?:c|y|yes|1) to confirm",
        r"(?:your )?(?:reservation|booking) (?:is )?(?:confirmed|for|on|at|reminder)",
        r"(?:check-?in|check in) (?:is )?(?:at|opens|now open)", r"reminder: you have", r"(?:your )?appt\.?",
        r"(?:service professional|technician|tech) .{0,120}(?:is )?on (?:the|their|his|her) way",
        r"i'?m (?:en|in) route", r"(?:join|joining) your video visit",
        r"(?:your )?(?:chat|call|visit) with us is coming up", r"your table is ready",
        r"(?:return to|come to) the host stand",
    ]),
    (Of::Lesser(Appointments), &[
        r"appointment", r"reservation", r"booking", r"reschedule", r"clinic", r"dentist", r"doctor", r"scheduled for",
    ]),
    (Of::Sure(Notices), &[
        r"(?:successfully )?(?:been )?unsubscribed", r"(?:reply|text|txt) start to",
        r"no (?:more|longer receive) (?:any )?(?:more )?messages", r"welcome to [a-z0-9]", r"you will receive up to",
        r"msg(?:\.| )?(?:&|and) ?data rates", r"msg frequency",
        r"thanks? (?:you )?for (?:your purchase|ordering|your order|visiting|parking|using|choosing|shopping)",
        r"(?:view|see) your (?:receipt|tickets|order)", r"receipt",
        r"(?:take|begin|share|complete) (?:a|our|the|this)? ?(?:quick |short )?survey", r"survey",
        r"(?:your )?feedback (?:is important|matters)", r"(?:rate|review) (?:your visit|my work|us|your experience)",
        r"tell us how we did", r"how did we do", r"share your thoughts", r"two[- ]factor",
        r"sign(?:ed)?[- ]in (?:from|to)", r"(?:pin|password|settings) (?:was|were|has been|have) changed",
        r"(?:didn'?t make this request|if this wasn'?t you|if you did not request)", r"verification link",
        r"(?:mobile )?authenticator", r"deposit of \$[\d,.]+", r"available balance", r"you'?ll be charged",
        r"return was accepted", r"documents?(?:\(s\))? (?:are|is) available",
        r"(?:subscriber )?profile has been deleted", r"membership expires", r"(?:card|payment method) on file",
        r"(?:invited you|rsvp)", r"(?:service|pickup|collection) (?:.{0,40} )?(?:is |has been )?delayed",
        r"your feedback", r"reply yes to (?:continue|confirm|join)", r"sent you a (?:new )?snap", r"free message",
        r"network msg", r"response has been recorded",
        r"(?:your )?(?:delivery|order) (?:from .{1,40} )?has been (?:canceled|cancelled)",
        r"(?:test )?results? (?:are ready|with you|is ready)", r"(?:the )?referral", r"patient alerts",
        r"automated (?:system|message)",
    ]),
    (Of::Lesser(Notices), &[
        r"(?:reply|txt|text) (?:help|stop)", r"opt[ -]?(?:out|in)", r"your account", r"account", r"notifications?",
        r"alerts?",
    ]),
];
