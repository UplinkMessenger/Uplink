// A hundred and fifty more, for the same threads (Matt, 2026-12-12: "give me 100 more with different levels of vulgarity that is
// allowed on X and be whitty without being cringy", then "make all them into images in the style of my emails"): 1 to 25
// clean, 26 to 50 mild, 51 to 75 swearing, 76 to 100 the most. The look is draw.cjs's. Drawn into hundred/ (not committed):
//
//   PW=<a node_modules folder>/playwright node email/2026-12-building/hundred.cjs        ONLY=3,40-50 draws some
//
const fs = require('fs'), path = require('path');
const { css, ic, pin, win, f, hex, rnd, chromium } = require('./draw.cjs');
const shot = f('email/2026-12-building/window.png');
const X = (inner) => `<div class="right">${inner}</div>`;
/** A chat: lines said by others, or by you after a ">". */
const C = (...m) => X(`<div class="panel chat">${m.map((t) => t[0] === '>' ? `<p class="me">${t.slice(1)}</p>` : `<p>${t}</p>`).join('')}</div>`);
/** A list of icon, name, value; the last row is lit. */
const R = (...l) => X(`<div class="panel rw">${l.map(([i, a, b], k) => `<div class="row ${k === l.length - 1 ? 'on' : ''}">${ic(i)}<span>${a}</span><b>${b}</b></div>`).join('')}</div>`);
/** A call: its name, and who is in it and what they are doing. */
const V = (name, ...who) => X(`<div class="panel vo"><header>${ic('headphones')}<b>${name}</b><span>${who.length} here</span></header><div class="wave">${Array.from({ length: 38 }, (_, i) => `<i style="height:${Math.round(14 + 84 * Math.abs(Math.sin(i * .55) * Math.sin(i * .21 + .4)) * (.6 + .4 * rnd()))}px"></i>`).join('')}</div>${who.map(([a, b]) => `<div class="wh"><u>${a[0]}</u><b>${a}</b><span>${b}</span></div>`).join('')}</div>`);
/** A window that asks something; the last button is lit. */
const D = (title, text, ...btns) => X(`<div class="panel dl"><h3>${title}</h3><p>${text}</p><div>${btns.map((b, i) => `<span class="${i === btns.length - 1 ? 'on' : ''}">${b}</span>`).join('')}</div></div>`);
const S = (n, label) => X(`<div class="st"><strong>${n}</strong><span>${label}</span></div>`);
const F = (name, size, note) => X(`<div class="panel fl"><i>${ic('file')}</i><b>${name}</b><span>${size}</span><div><u></u></div><p>${note}</p></div>`);
const N = (text) => X(`<div class="nt">${text}</div>`);
const I = (icon, cap) => X(`<div class="big">${ic(icon)}<b>${cap}</b></div>`);
// Parts of the app itself, close up.
const ZONES = { banner: [150, 90, 750, 552], lounge: [165, 990, 735, 560], poll: [1040, 848, 820, 632] };
const Z = (zone, p) => { const [x, y, w, h] = ZONES[zone], k = 666 / w; return X(`<div class="zm" style="height:${Math.round(h * k)}px;background:url(${shot}) ${-x * k}px ${-y * k}px / ${2880 * k}px"></div>`) + (p ? pin(...p, 'left:800px;top:644px') : ''); };
const W = (...p) => win + pin(...p, 'left:800px;top:572px');
const SEAL = (l = 'Your group sees this', r = 'We see this') => `${win}<div class="cut"><div class="hex">${Array.from({ length: 34 }, () => `<p style="opacity:${(.45 + rnd() * .55).toFixed(2)}">${hex(24)}</p>`).join('')}</div></div><span class="tag" style="left:800px;top:88px">${l}</span><span class="tag hot" style="left:1290px;top:634px">${r}</span>`;
const CALL = `<img class="card" src="${f('email/2026-12-building/call.png')}">`;

// [headline's lines, "*" for the accent; the line under it; what's on the right]
const ALL = [
  // Clean
  ['Group chat for|people who close|the door *when|*they’re on the phone.', 'You know who you are. We don’t.', V('Door’s closed', ['Mom', 'whispering anyway'], ['You', 'pacing'], ['Theo', 'in the car, parked'])],
  ['It’s a chat app.|It does the chatting.|*That’s the pitch.', 'Voice and screen sharing too, if you want to get fancy.', W('message-circle', 'You can send a message', 'Then someone can send one back.')],
  ['The group chat,|but the walls|*don’t have ears.', 'Sealed on your device before it goes anywhere.', SEAL('In the room', 'The walls')],
  ['A messaging app|with nothing|*to unlock.', 'No tiers. No perks. You already have all of it.', R(['message-circle', 'Chat', 'have it'], ['headphones', 'Voice', 'have it'], ['screen-share', 'Screen sharing', 'have it'], ['palette', 'Colors', 'have it'], ['lock-keyhole', 'Left to unlock', 'nothing'])],
  ['A place for|your friends to|*ignore your messages|*in private.', 'We can’t see who’s ignoring you. But it’s Theo.', C('>anyone around tonight?', '>hello', '>ok cool', '>I can see you’re all online', 'who’s this')],
  ['The only people|listening are|*the ones pretending to.', 'Voice rooms nobody outside can hear.', V('Weekly catch-up', ['Priya', 'talking'], ['Theo', '“mm-hm”'], ['Mara', 'playing a game'], ['Jo', 'asleep'])],
  ['Somewhere to plan|*the surprise party.', 'Nobody finds out. Unless you add her to the group again.', C('ok she has NO idea', 'cake’s sorted', '>who’s bringing her', 'wait is she in this chat', 'hi guys')],
  ['No premium tier,|so nobody gets to be|*weird about it.', 'Group chat where everyone has the same one.', C('did you see my new badge', '>there are no badges', 'my profile perk?', '>no perks either', 'then what makes me better than you', '>nothing, Greg')],
  ['We made a chat app|and forgot to add|*the part where you pay.', 'We’re not going back for it.', D('Choose your plan', 'Oh. We don’t have those. Sorry, this screen is empty.', 'Continue')],
  ['A quiet place|on the internet.|*Then your friends join.', 'Private voice rooms. Bring your own noise.', V('Quiet time', ['You', 'reading'], ['Dave', 'has a trumpet'])],
  ['A server for your|4 friends and the|46 people who|*never talk.', 'We love them too.', R(['message-circle', 'People who talk', '4'], ['eye', 'People who read it all', '11'], ['volume-x', 'Muted since March', '34'], ['ghost', 'Nobody knows who this is', '1'])],
  ['Chat so private,|we have to ask you|*how it’s going.', 'So. How’s it going?', D('How’s the chat?', 'We can’t look, so we thought we’d ask.', 'It’s fine', 'Mind your business')],
  ['An app where|“who’s paying for this?”|*is never a message.', 'Nobody is. There’s nothing to pay for.', C('>guys the app is down', 'did someone stop paying', '>there’s nothing to pay', 'oh', 'it was my wifi')],
  ['Your group chat,|*minus the landlord.', 'Nobody collects on the first of the month.', R(['calendar-days', 'Due on the 1st', '$0'], ['receipt', 'Late fee', '$0'], ['door-open', 'Deposit', '$0'], ['key-round', 'Who has the keys', 'just you'])],
  ['A chat app whose|business is none|of yours, and|*the other way around.', 'Open source, though. So our business is sort of yours.', SEAL('Your business', 'Our view of it')],
  ['Screen sharing sharp|enough to see your|friend’s *94 open tabs.', 'Nobody’s judging. Everybody’s judging.', S('94', 'tabs, and one of them is playing music')],
  ['Voice chat good|enough to hear|*who’s eating.', 'Up to 510 kb/s, stereo. It’s chips.', V('Dinner’s ready', ['Jo', 'chips'], ['Mara', 'knows it’s Jo'], ['Theo', 'crunching, muted too late'])],
  ['A place to say|“this stays between us”|*and mean it.', 'Between you, them, and a server that can’t read a word.', C('this stays between us', '>obviously', 'I mean it', '>so do I', 'I ate your leftovers')],
  ['We’d tell you what|people use it for|*but we have no idea.', 'Could be anything. Probably lunch.', S('?', 'most popular topic this week')],
  ['Signing up is|the step|*we left out.', 'No email. No phone number. Just start a call.', CALL],
  ['It asks for your name|and takes whatever|*you give it.', 'Welcome, Batman 2.', D('What should we call you?', 'Anything’s fine. We have no way to check.', 'Batman 2')],
  ['It’s like passing notes,|but the teacher|*can’t read them.', 'And nobody has to eat the evidence.', N('do you like group chats?<br><br>☐ yes<br>☐ no<br>☒ only private ones')],
  ['Encrypted group chat.|Mostly used to ask|*what time.', 'Serious security for “running 10 late.”', C('what time', '>7', 'who’s coming', '>everyone', 'ok so what time')],
  ['The most secure way|to send a picture|*of your lunch.', 'Nobody will ever know about the second sandwich.', F('lunch.jpg', '4.2 MB', 'Sealed before it left your phone')],
  ['A home for the|group chat you’d|hate to see|*read aloud.', 'You just thought of one. Yes, that one.', I('megaphone', 'Never happening')],
  // Mild
  ['A chat app that|minds its own|*damn business.', 'Nothing to see here. Literally, for us.', R(['message-circle', 'What you said', 'no idea'], ['users', 'What they said', 'no idea'], ['image', 'That picture', 'no idea'], ['ghost', 'Are we curious', 'a little'])],
  ['The banner is|a picture, not a|*damn fundraiser.', 'Pick one. It’s up. Done.', Z('banner', ['image', 'Raised so far: $0', 'Goal: also $0.'])],
  ['The last one wanted|to see my|*damn ID.', 'So we’re building one that doesn’t.', D('Please hold up your ID', 'Kidding. You’re here to talk to your friends.', 'Go in')],
  ['Voice chat that|doesn’t sound like|*a drive-thru|*from hell.', 'Up to 510 kb/s, stereo. You’ll hear every word of it.', V('Order up', ['Them', '“kssht numbr fve”'], ['Us', '“number five, please”'])],
  ['You make it weird.|We can’t see|*a damn thing.', 'We make the group chat. The rest is on you.', SEAL('You, making it weird', 'Us')],
  ['An app for|talking crap in|*complete privacy.', 'Sealed end to end, for everyone’s sake.', C('did you see what he wore', '>to the WEDDING', 'cargo shorts', '>at his own', 'at his OWN')],
  ['Our privacy policy:|we don’t know who|*the hell you are.', 'Sorry if we’ve met.', R(['user-round', 'Name', 'whatever you typed'], ['mail', 'Email', 'never got one'], ['phone', 'Phone', 'didn’t need it'], ['circle-question-mark', 'Who you are', 'beats us'])],
  ['Charging for colors|is a hell of a thing|*to do to people.', 'Ours come with the app. All of them.', D('Unlock green?', 'No. Stop. It’s a color. It’s on the house.', 'Have some green')],
  ['Watch your friend|be bad at games in|*damn near perfect detail.', 'Video up to 4K. They’ve never looked worse.', R(['gamepad-2', 'Kills', '0'], ['ghost', 'Deaths', '19'], ['mic', 'Blamed the lag', '12 times'], ['monitor', 'Actual lag', 'none'])],
  ['A server where|nobody begs.|*Have some damn|*dignity.', 'No levels to reach. No boosts to ask for.', C('@everyone', 'please', 'we’re so close', '>to what', 'a picture', '>go to bed')],
  ['Who the hell is|paying monthly|to send|*a bigger file?', 'Up to 2 GB here. Just send it.', F('wedding-video.mov', '1.8 GB', 'Sent. That’s it, that’s the feature.')],
  ['Half-assed|group chats,|*fully encrypted.', 'Military-grade protection for “lol”.', C('lol', '>lol', 'k', '>lmk', 'haha yeah')],
  ['Be a dumbass|among friends and|*nobody else.', 'What happens in the group stays sealed in the group.', C('hypothetically', '>no', 'how deep is too deep for a lake', '>what did you do', 'hypothetically a Corolla')],
  ['We took out the|subscription. It works|*just as damn well.', 'Turns out that part wasn’t holding anything up.', R(['message-circle', 'Chat', 'still works'], ['headphones', 'Calls', 'still work'], ['screen-share', 'Screen share', 'still works'], ['receipt', 'Subscription', 'gone'])],
  ['It doesn’t need to|know your birthday.|*You’re not getting|*crap anyway.', 'Happy whenever it is.', D('When’s your birthday?', 'Never mind. We were never going to do anything about it.', 'Fair')],
  ['For the one|poor bastard|who pays for|*the whole server.', 'Hi Kyle. Put your card away.', R(['users', 'Members', '212'], ['user-check', 'Enjoying the banner', '212'], ['wallet', 'Paying for it', 'Kyle'])],
  ['Encrypted so hard|we can’t settle|your arguments.|*Work it out, dumbasses.', 'We’d scroll up for you. We can’t.', C('you said Tuesday', '>I said Thursday', 'ask Uplink they’ll know', '>they can’t read it', 'then I’m right')],
  ['We don’t want|your phone number.|We’re not going to|*damn well call you.', 'You can keep your email too.', I('phone-off', 'We wouldn’t know what to say')],
  ['Send the|whole file.|The whole|*big-ass file.', 'Up to 2 GB. As it is, not squashed.', F('final_FINAL_v9.zip', '1.9 GB', 'Yes, all of it')],
  ['It’s a group chat.|It doesn’t have|*levels, damn.', 'If you want to rank up, go touch a video game.', S('LV. 0', 'where everyone starts, and stays')],
  ['We looked like hell|for a reason to add|*an upgrade button.', 'Didn’t find one. Sorry to the button.', D('Upgrade to…', 'This. This is it. You’re on it.', 'Great')],
  ['Voice rooms for|grown-ass adults|who still say|*“hop on.”', 'Bedtime is 10:30 and everyone knows it.', V('hop on', ['Sam', 'one more game'], ['Jo', 'has work at 7'], ['You', 'has work at 6'])],
  ['Your messages are|your own|*damn problem now.', 'We can’t read them, fix them or unsend that one for you.', C('>wait', '>wrong chat', '>WRONG CHAT', 'who’s “the big idiot”', '>hi boss')],
  ['We built a chat app|that can’t snitch.|*It doesn’t know crap.', 'You can’t repeat what you never heard.', R(['circle-question-mark', 'What did they say?', 'dunno'], ['user-round', 'Was it about me?', 'couldn’t say'], ['image', 'Any pictures?', 'sealed'], ['volume-x', 'Anything at all?', 'nope'])],
  ['A group chat that’ll|outlive the group’s|*damn attention span.', 'Beach trip 2019 lives on in our hearts.', C('BEACH TRIP!!', 'who’s driving', '>me', 'what day', 'anyone?', 'guys it’s December')],
  // Swearing
  ['Group chat where|your shit stays|*your shit.', 'Sealed on your device. The relay can’t read a word.', SEAL('Your shit', 'Our copy of your shit')],
  ['A chat app for|*talking shit.', 'Sealed end to end, as it should be.', Z('lounge', ['lock', 'Nobody else can hear', 'Say what you came to say.'])],
  ['We can’t read your|messages. We saw the|bug reports. *Holy|*shit, thank god.', 'Some of you are having a time.', R(['bug', 'Bug', 'won’t send'], ['message-circle', 'What were you sending?', '“don’t ask”'], ['ghost', 'Did we ask?', 'no'])],
  ['Group chat that|isn’t trying to sell|you shit *in the corner|*of the screen.', 'The corner is empty. Enjoy the corner.', D('Limited time offer!', 'There’s no offer. We just never get to use this window.', 'Close it')],
  ['Got pissed off|at a pop-up.|*Built a whole chat app.', 'Some people just click “Maybe later.”', D('Try it free for 7 days!', 'And then we’ll charge you for the same chat app.', 'Maybe later', 'Build my own')],
  ['No boosts.|No levels.|*No bullshit.', 'Group chat and voice, all of it, for everyone.', R(['rocket', 'Boosts', 'none'], ['chart-column', 'Levels', 'none'], ['store', 'Plans', 'none'], ['trash-2', 'Bullshit', 'none'])],
  ['For the shit you’d|have to explain|*to HR.', 'Keep it off the work chat. Please.', C('is this the work chat', '>no', 'you sure', '>positive', 'ok so about Karen')],
  ['It knows|jack shit|about you.|*By design.', 'We can’t lose what we never had.', S('0', 'emails, phone numbers and IDs we asked you for')],
  ['Our file on you|fits on|*a sticky note.', 'We lost the note.', N('no idea.<br>some shithead, probably.<br><br>seems nice')],
  ['You open it and|talk shit. *Why did|*this ever cost money?', 'Genuinely asking.', R(['app-window', 'Open it', '$0'], ['message-circle', 'Talk shit', '$0'], ['door-open', 'Close it', '$0'])],
  ['Voice so clear|you can hear exactly|*how full of shit he is.', 'Up to 510 kb/s, stereo. Every um.', V('His big plan', ['Dave', '“trust me on this”'], ['You', 'muted, laughing'], ['Priya', 'also muted'])],
  ['A monthly plan to|share a screen? That|shit’s called|*a window.', 'We left ours open.', I('app-window', 'Look, a window')],
  ['For friends you’d|never let post|*this shit publicly.', 'A private place, for everyone’s protection.', C('should I tweet this', '>no', 'you haven’t read it', '>no', 'ok I’ll just send it here')],
  ['You’re here to|send memes,|*not board a plane,|*for shit’s sake.', 'No ID. No selfie. Shoes stay on.', R(['user-round', 'Passport', 'no'], ['eye-off', 'Face scan', 'no'], ['package', 'Liquids over 100 ml', 'go for it'], ['smile', 'Memes', 'proceed to gate'])],
  ['Group chat with|the bullshit|taken out. *Turns out|*that was most of it.', 'What’s left is the part you opened it for.', W('brush-cleaning', 'All cleaned up', 'It’s just your friends in here now.')],
  ['Building the app|I’d want my own|*dumb shit sent through.', 'And I send a lot of dumb shit.', C('>look at this bird', '>LOOK at him', '>he’s got a little hat', 'it’s 3am', '>he’s got a HAT')],
  ['Somewhere to|shitpost with an|*audience of six.', 'Six people who’ll never let you live it down.', V('Open mic', ['You', 'bombing'], ['Theo', 'heckling'], ['Mara', 'filming, the traitor'])],
  ['We could promise.|Instead we built it so|*our promise isn’t|*worth shit.', 'You don’t have to trust us. We can’t read it either way.', SEAL('What you sent', 'What we could leak')],
  ['It’s open source,|so if we’re bullshitting|*you can go check.', 'Please do. Bring a friend who reads Rust.', R(['code', 'The code', 'public'], ['git-branch', 'The license', 'MIT'], ['search', 'Checking up on us', 'encouraged'], ['lock', 'Your chats', 'still private'])],
  ['The only thing it|costs you is your friends’|*shitty opinions.', 'Unlimited, at no extra charge.', Z('poll', ['circle-dollar-sign', '$0, plus the emotional toll', 'You chose these people.'])],
  ['What’s in the chats?|*Beats the shit|*out of us.', 'End-to-end encrypted. We’ve stopped wondering.', S('¯\\_(ツ)_/¯', 'a full report of what we can see')],
  ['Paying to change|a chat app’s color is some|*shit your grandkids|*will ask about.', 'And you’ll have no answer.', C('grandpa what was $9.99', '>a lot back then', 'what did you get', '>purple', 'just purple?', '>it was a nice purple')],
  ['Made for tiny|servers with|*big shit to say.', 'Four people. Eleven thousand messages.', Z('banner', ['users', 'Small server, strong opinions', 'Mostly about sandwiches.'])],
  ['“Why another|chat app?”|*The others got shitty.', 'That’s the whole origin story.', C('why another chat app', '>have you seen the other ones', 'yeah', '>yeah', 'ok where do I sign up', '>you don’t')],
  ['“None of our business.”|We wrote code so|it can’t be. *Took a|*shitload of work.', 'Worth it. Still none of our business.', SEAL('Your business', 'None of ours')],
  // Full send
  ['A chat app that|doesn’t give a fuck|*who you are.', 'Respectfully.', D('Who are you?', 'Doesn’t matter. Come in. There’s snacks.', 'Come in')],
  ['For people who want|to be left the fuck alone,|*together.', 'Private group chat and voice.', V('Alone time', ['You', 'saying nothing'], ['Priya', 'also nothing'], ['Theo', 'it’s perfect'])],
  ['It’s free.|There’s no catch.|*We were also|*suspicious as fuck.', 'We read our own code twice.', C('what’s the catch', '>there isn’t one', 'ok but what’s the catch', '>it’s open source, go look', 'I looked', '>and?', 'huh')],
  ['What’s in your|messages? *No fucking|*clue. That’s the|*product.', 'Sealed end to end. We’re proud of knowing nothing.', SEAL('Your messages', 'No fucking clue')],
  ['Reaching for your ID?|Nah, you’re good.|*Like a fucking adult.', 'You get to come in because you showed up.', D('ID, please', 'Nah, you’re good. Go on in.', 'Thanks')],
  ['Fuck it,|*we made our own.', 'Group chat, voice and screen sharing. Ours, and now yours.', W('circle-check', 'It’s pretty good', 'We use it to argue about it.')],
  ['HD is free.|It’s 2026.|*What the fuck|*are we doing?', 'Video up to 4K. It was never going to be an upgrade.', R(['monitor', 'Video', 'up to 4K'], ['volume-2', 'Call sound', 'up to 510 kb/s'], ['calendar-days', 'The year', '2026'], ['wallet', 'HD', '$0'])],
  ['Some of you are|out of your|fucking minds. *Keep|*it between friends.', 'That’s what private group chat is for.', C('quick question', 'could I fight a goose', '>one goose?', 'starting with one', '>STARTING')],
  ['A server banner is|a fucking picture.|*Upload the fucking|*picture.', 'You pick it. It’s there. Nobody had to boost anything.', Z('banner', ['image', 'Look at that', 'A fucking picture.'])],
  ['We know fuck all|about our users.|*We’d like to keep|*it that way.', 'Please stop introducing yourselves.', S('FA', 'what we know about you, in full')],
  ['Ask “are you|fucking serious”|*in crystal clear|*stereo.', 'Open at 2am, when it matters.', V('2:07 am', ['You', '“are you fucking serious”'], ['Dave', 'fucking serious'], ['Jo', 'getting her keys'])],
  ['Chat. Voice.|Screen share.|*No fucking quests.', 'You don’t have to complete anything to talk to your friends.', R(['message-circle', 'Chat', 'yes'], ['headphones', 'Voice', 'yes'], ['screen-share', 'Screen share', 'yes'], ['map-pinned', 'Quests', 'fuck no'])],
  ['Your group chat|is nobody’s|fucking business.|*Especially ours.', 'So we built it to keep us out too.', SEAL('You lot', 'Us, kept out')],
  ['Stop fucking|changing things.|*Why do you want|*my face?', 'What people want from a chat app. We took notes.', N('what people want:<br><br>1. stop fucking<br>changing it<br><br>2. why are you asking<br>for my face')],
  ['It respects your|privacy. And Dave’s,|*who fucking shouldn’t|*have said that.', 'Sealed end to end, Dave. This time.', C('well I think your sister is', '>Dave', 'what', '>she’s in this chat', 'hi Dave')],
  ['No email. No phone.|No ID. *What would we|*even fucking do with it?', 'It’d just sit there. Taking up space. Getting leaked.', R(['mail', 'Email', 'keep it'], ['phone', 'Phone number', 'keep it'], ['user-round', 'ID', 'keep it'], ['package', 'What we’d do with it', 'fuck all'])],
  ['Encrypted|group chat for|discussing absolutely|*fuck all.', 'Four hours last night. Nobody can say about what.', C('so anyway', '>yeah', 'mad', '>so mad', 'anyway', '>anyway')],
  ['Years of work|so you can type|*“lol.” Fucking|*worth it.', 'The most carefully protected three letters on earth.', C('so how’s the encryption', '>lol')],
  ['The pitch deck is|one slide. “Group chat,|*but fuck off.”', 'We think it’s strong.', X('<div class="sl"><small>1 of 1</small><b>Group chat,<br>but fuck off.</b><i>Questions?</i></div>')],
  ['“Don’t screenshot this”|is all you have to|*fucking worry about.', 'Everyone outside the room, we’ve handled.', C('don’t screenshot this', '>I would never', 'Theo', '>he’s typing', 'THEO')],
  ['No growth team.|Tell a friend.|*Or don’t, fuck it.', 'This image is the marketing department.', D('Invite your friends!', 'Or don’t. You know them better than we do.', 'Maybe', 'Fuck it')],
  ['You can read our code.|We can’t read your chat.|*That’s how it|*should fucking work.', 'Open source app. Sealed conversations.', R(['code', 'You, reading our code', 'go ahead'], ['lock', 'Us, reading your chat', 'can’t'], ['circle-check', 'As it should be', 'fucking yes'])],
  ['We’ll never ask you|to rate your call.|*It was fucking fine.', 'You were there. You know how it went.', D('How was your call?', 'Never mind. You were there. It was fucking fine.', 'It was fine')],
  ['Sealed end to end,|so when it all goes|to shit *it’s your own|*fucking fault.', 'We were never in the room.', C('who told her', '>not me', 'not me', 'not Uplink, they can’t read it', '>…', 'THEO')],
  ['It’s private.|It’s free.|*What the fuck else|*do you want?', 'Group chat, voice and screen sharing. Go get your friends.', Z('lounge', ['headphones', 'They’re already in there', 'Hop on.'])],
  // 101 to 150: "give me some that don't have swear words i want another 50" (Matt, 2026-12-12).
  ['“On my way” is the|biggest lie in|*any group chat.', 'Sealed end to end, so it’s safe with us.', C('>on my way', 'are you', '>yes', 'I can hear your shower')],
  ['We can’t read it.|We can’t sell it.|*We can’t even help.', 'Your chats are sealed. We’re as lost as you are.', D('Support', 'We’d love to look into your chat. We can’t. Have you tried asking them?', 'Fine')],
  ['A group chat|that changes its name|*every day.', 'Pick a name, a color and a picture. Then fight about it.', R(['pencil', 'Monday', '“the crew”'], ['pencil', 'Tuesday', '“the crew 2”'], ['pencil', 'Wednesday', '“dave’s hair”'], ['check', 'Final answer', '“dave’s hair”'])],
  ['Voice chat so good|*you’ll stay on|*after the game.', 'Up to 510 kb/s, stereo.', V('just one more', ['Sam', 'game ended at 9'], ['You', 'it’s 1am'], ['Jo', 'telling a story'])],
  ['Your grandma|could use it. *She’d be|*the loudest one there.', 'No account to make. No password to forget.', V('Sunday call', ['Grandma', '“CAN YOU HEAR ME”'], ['You', 'yes grandma'], ['Dad', 'on mute, talking'])],
  ['It costs less than|a coffee. *It costs less|*than anything, really.', 'There’s no plan, so there’s no price.', R(['utensils', 'Coffee', '$6'], ['play', 'That show you don’t watch', '$16'], ['calendar-days', 'The gym', 'let’s not'], ['message-circle', 'Uplink', '$0'])],
  ['A group chat with|a living room|*attached.', 'Chat in one space, talk in the next.', Z('lounge', ['headphones', 'The Lounge is open', 'Shoes off, please.'])],
  ['No ringing.|*Just walk in.', 'Voice rooms that are always open, like a kitchen.', V('The kitchen', ['Mara', 'making toast'], ['Theo', 'came for the toast'])],
  ['Bring the whole|friend group.|*Even that one.', 'You know who. He knows too.', R(['user-check', 'Mara', 'in'], ['user-check', 'Theo', 'in'], ['user-check', 'Jo', 'in'], ['user-plus', 'Greg', '…fine, in'])],
  ['Share your screen,|*not your life story.', 'We only need a name, and it can be a silly one.', R(['screen-share', 'Your screen', 'sure'], ['mail', 'Your email', 'not needed'], ['map-pin', 'Your address', 'never asked'], ['book-open', 'Your life story', 'tell your friends'])],
  ['Our best feature|is the one|*we didn’t build.', 'Some things are better left out.', R(['check', 'Group chat', 'built it'], ['check', 'Voice', 'built it'], ['check', 'Screen sharing', 'built it'], ['x', 'Reading your chats', 'didn’t'])],
  ['You have 3 group|chats with the same|*four people.', 'Here’s a good home for the fourth.', R(['message-circle', 'the group', 'quiet since May'], ['message-circle', 'the group (no Greg)', 'busy'], ['message-circle', 'the REAL group', 'Greg found it'], ['message-circle', 'the group, on Uplink', 'hi Greg'])],
  ['Big files.|Small talk.|*Both free.', 'Up to 2 GB a file. No limit on “how was your week.”', F('trip-photos.zip', '1.7 GB', '412 photos, 11 good ones')],
  ['A private room|for your worst|*movie opinions.', 'Sealed end to end. It’s for the best.', C('the third one’s the best', '>the third what', 'the third any of them', '>get out', 'no')],
  ['We don’t have|an algorithm. *You have|*Theo sending links.', 'No feed. Just your friends, in order.', C('watch this', 'it’s only 47 minutes', '>Theo', 'it gets good at 40')],
  ['No feed.|No followers.|*Just people.', 'A few good ones is plenty.', R(['layout-list', 'Feed', 'none'], ['users', 'Followers', 'none'], ['flame', 'Streaks', 'none'], ['smile', 'Friends', 'a few good ones'])],
  ['You can miss a day.|*Nothing happens.', 'No streaks to keep alive. Your friends still like you.', S('0', 'day streak, and nobody minds')],
  ['Go outside.|*The chat will|*still be there.', 'We’ll hold your place.', D('You were gone 3 days', 'Nice. How was it?', 'Sunny')],
  ['For friends in three|time zones and|*no agreement.', 'Somebody is always awake. It’s usually Jo.', R(['sunrise', 'Mara', '9:00 am'], ['sun', 'Theo', '5:00 pm'], ['clock', 'Jo', '2:00 am'], ['calendar-x', 'A time that works', 'never'])],
  ['Long distance,|*minus the distance.', 'Voice, video and screen sharing, in full quality.', V('Movie night', ['You', '“ready? press play”'], ['Priya', '“wait, snacks”'])],
  ['Scheduling|game night is|*the final boss.', 'We can’t fix it. We can give you somewhere to argue.', C('saturday?', '>can’t', 'sunday?', '>Mara can’t', '2031?', '>works for me')],
  ['A study group|where someone|*might study.', 'Screen sharing, for the one person with notes.', V('STUDYING', ['Priya', 'studying'], ['You', '“what chapter”'], ['Theo', 'has snacks'])],
  ['Your band’s|group chat needs|*better sound.', 'Up to 510 kb/s, stereo. The drummer’s still late.', V('Band practice', ['Mara', 'in tune'], ['Theo', 'thinks he’s in tune'], ['Sam', '“on my way”'])],
  ['Send the original.|*Not the blurry one.', 'Files go whole, up to 2 GB. Nothing gets squashed.', F('us-at-the-lake.png', '38 MB', 'Every pixel made it')],
  ['A screenshot of|a screenshot of|a screenshot?|*Not in this house.', 'Send the real thing. It fits.', C('what does it say', '>“ham”, I think', 'zoom in', '>I did', '>could be “harm”')],
  ['A family chat,|*but you picked|*the family.', 'Give it a name, a face and a banner.', Z('banner', ['users', 'Found family', 'Helmets and all.'])],
  ['“Can everyone see|my screen?”|*Yes. It’s always yes.', 'Screen sharing that’s hard to miss.', V('Quick question', ['You', '“can you see it”'], ['Priya', 'yes'], ['Theo', 'yes'], ['Jo', '“which screen”'])],
  ['You’re on mute.|*You’ve been on mute|*this whole time.', 'We’d have told you, but we can’t hear you either way.', I('mic-off', 'It was a great story, too')],
  ['We don’t know|your birthday.|*Your friends should.', 'We never asked. They have no excuse.', D('It’s somebody’s birthday', 'We don’t know whose. Might want to check.', 'Oh no')],
  ['The code is open.|The chats are closed.|*Not the other|*way around.', 'Open source app. Sealed conversations.', SEAL('Closed to everyone else', 'All that gets out')],
  ['A lock on the door,|and nobody has|*a spare key.', 'Not even us.', I('lock-keyhole', 'We checked our pockets')],
  ['Even our servers|mind their|*own business.', 'They pass it along and can’t read a word.', R(['mail', 'Got a message', 'yes'], ['arrow-right', 'Passed it on', 'yes'], ['smile', 'Had an opinion', 'no'], ['lock', 'Read it', 'couldn’t'])],
  ['We’d make|*a terrible witness.', 'We were there. We understood none of it.', D('What did you see?', 'Some scrambled letters. Very neat ones.', 'No further questions')],
  ['Privacy settings:|*already on.', 'Your chats are sealed from the first message.', D('Turn on privacy?', 'It’s on. It was on before you got here.', 'Oh, nice')],
  ['A chat app that|never emails you.|*It can’t.', 'It doesn’t have your address.', S('0', 'unread emails from us')],
  ['Free to join.|Free to look around.|*Free to leave.', 'We’d miss you. We just wouldn’t know it was you.', R(['door-open', 'Coming in', 'free'], ['code', 'Reading the code', 'free'], ['log-out', 'Leaving', 'also free'])],
  ['The only tiers|in here are|*about breakfast.', 'Nobody’s a premium friend.', R(['utensils', 'Pancakes', 'S tier'], ['utensils', 'Cold pizza', 'S tier'], ['utensils', 'Toast', 'B tier'], ['utensils', 'Theo’s oats', 'we need to talk'])],
  ['Your server.|Your banner.|*Your odd taste.', 'Pick any picture you like. Nobody’s stopping you.', Z('banner', ['image', 'Nice banner', 'Bold choice.'])],
  ['Let the group|decide. *What could|*go wrong?', 'Polls, for when nobody will just pick a place.', Z('poll', ['chart-column', 'The people have spoken', 'The people are unwell.'])],
  ['Make a space|for anything.|*Even that.', 'Chat, voice and files, sorted how you like.', R(['message-circle', 'general', 'busy'], ['message-circle', 'pets', 'busier'], ['message-circle', 'plants', 'thriving'], ['message-circle', 'plants we lost', 'also thriving'])],
  ['Dog pictures|deserve|*full resolution.', 'No squashing. That’s a good boy.', F('good-boy.jpg', '24 MB', 'Every whisker accounted for')],
  ['Be on a call|before the|*kettle boils.', 'No download. Send a code and start talking.', CALL],
  ['From “we should|catch up” to|*catching up.', 'Start a call from our home page and send the code.', C('we should catch up!', '>we should!!', 'it’s been two years', '>here’s a code. now.', 'oh. ok! hi!')],
  ['Where the good|jokes go.|*Yours too.', 'Nobody outside the chat will ever know.', C('>why did the chicken', 'no', '>you don’t know this one', 'we know all of them', '>it’s about a duck')],
  ['Nobody joins|a chat app for|*the chat app.', 'We know. Bring your friends and forget we’re here.', W('users', 'This is the good part', 'We’re just the walls.')],
  ['We built the room.|*You bring|*the people.', 'Voice, chat and a place to put your stuff.', Z('lounge', ['door-open', 'Come on in', 'Sit anywhere.'])],
  ['Works on your laptop,|your phone and your|friend’s *weird|*Linux thing.', 'Yes, even his.', R(['laptop', 'Mac', 'yes'], ['app-window', 'Windows', 'yes'], ['smartphone', 'Android', 'yes'], ['terminal', 'Weird Linux thing', 'especially'])],
  ['The quiet ones|*read everything.', 'We see you, Jo. Well, we don’t. But they do.', C('just us in here then', '>just us', 'ok so about Jo', 'hi', '>hi Jo')],
  ['Tell them|*about your day.', 'That’s what it’s for, really.', C('how was today', '>long', 'want to talk?', '>yeah. hop in', 'one sec, getting tea')],
  ['Good friends.|Good sound.|*Good night.', 'Nobody has to hang up first.', V('last one, promise', ['Jo', 'asleep on the call'], ['Mara', 'whispering'], ['You', 'still here'])],
];
// "I feel like posting fuck is a bit too far, censor them with stars", "only one star like f*ck", "same with sh*t and
// whatnot" (Matt, 2026-12-12): starred as it is drawn, after the headline's own stars are read. Damn, hell and crap stay.
const starred = (html) => html.replace(/(f)u(ck)/gi, '$1*$2').replace(/(sh)i(t)/gi, '$1*$2').replace(/((?:dumb|half-|grown-|big-)a)s(s)/gi, '$1*$2').replace(/\b(b)a(stard)/gi, '$1*$2').replace(/\b(p)i(ssed)/gi, '$1*$2');
const PAL = ['210,255,77', '255,122,61', '86,190,255', '255,122,217', '74,222,128', '176,140,255', '255,201,51', '64,224,208', '255,92,108'];
const FACTS = {
  seal: ['lock', 'Sealed end to end', 'our relay can’t read a word'], free: ['wallet', 'No paid plan', 'nothing to subscribe to'], open: ['git-branch', 'Open source', 'MIT licensed'],
  all: ['laptop', 'On everything you use', 'Mac, Windows, Linux, Android'], none: ['user-x', 'No account', 'no email, no phone number'], hd: ['volume-2', 'Full quality', 'up to 4K and 510 kb/s'],
};
const SETS = [['seal', 'none', 'open'], ['free', 'seal', 'all'], ['none', 'hd', 'free'], ['open', 'seal', 'hd']];
const more = `
  .cut { background: #08080a; } .sub, .dl p, .st span { text-wrap: balance; }
  .right { left: 850px; top: 60px; width: 666px; height: 690px; display: flex; flex-direction: column; justify-content: center; z-index: 2; }
  .chat { padding: 34px 32px; display: flex; flex-direction: column; gap: 13px; align-items: flex-start; } .chat p { max-width: 560px; padding: 15px 26px 16px; border-radius: 28px; background: #26262b; font-size: 33px; font-weight: 550; line-height: 1.2; letter-spacing: -.015em; } .chat p.me { align-self: flex-end; background: var(--a); color: #0b0b0b; font-weight: 650; }
  .rw { padding: 14px; } .rw .row span { white-space: nowrap; } .rw .row b { white-space: nowrap; }
  .vo { padding: 32px 36px 26px; } .vo header { display: flex; align-items: center; gap: 18px; } .vo header svg { width: 46px; height: 46px; color: var(--a); } .vo header b { font-size: 37px; letter-spacing: -.02em; } .vo header span { margin-left: auto; font-size: 25px; font-weight: 650; color: var(--a); } .wave { display: flex; align-items: center; justify-content: space-between; height: 126px; margin: 20px 0 14px; } .wave i { width: 9px; border-radius: 5px; background: var(--a); }
  .wh { display: flex; align-items: center; gap: 20px; height: 78px; border-top: 1.5px solid rgba(255,255,255,.08); font-size: 29px; } .wh u { width: 50px; height: 50px; border-radius: 50%; display: grid; place-items: center; text-decoration: none; font-size: 24px; font-weight: 800; color: var(--a); background: rgba(var(--ac),.2); } .wh b { font-weight: 700; } .wh span { margin-left: auto; color: rgba(255,255,255,.66); white-space: nowrap; }
  .dl { padding: 50px 48px 46px; } .dl h3 { font-size: 46px; line-height: 1.12; letter-spacing: -.03em; } .dl p { margin: 20px 0 40px; font-size: 30px; line-height: 1.4; color: rgba(255,255,255,.74); } .dl div { display: flex; gap: 16px; } .dl div span { flex: 1; text-align: center; padding: 20px 10px; border-radius: 16px; background: #26262b; font-size: 27px; font-weight: 700; letter-spacing: -.02em; white-space: nowrap; } .dl div .on { background: var(--a); color: #0b0b0b; }
  .st { text-align: center; } .st strong { display: block; font: italic 900 330px/1 Saira; color: var(--a); text-shadow: 0 0 90px rgba(var(--ac),.5); white-space: nowrap; } .st span { display: block; margin: 24px auto 0; max-width: 560px; font-size: 33px; font-weight: 600; line-height: 1.35; color: rgba(255,255,255,.86); }
  .fl { padding: 46px; text-align: center; } .fl i { display: grid; place-items: center; width: 170px; height: 170px; margin: 0 auto 28px; border-radius: 40px; background: rgba(var(--ac),.16); color: var(--a); } .fl i svg { width: 108px; height: 108px; } .fl b { display: block; font-size: 44px; letter-spacing: -.03em; } .fl span { display: block; margin-top: 8px; font-size: 30px; color: rgba(255,255,255,.66); } .fl div { height: 14px; margin: 34px 0 22px; border-radius: 7px; background: var(--a); } .fl p { font-size: 28px; font-weight: 600; }
  .nt { align-self: center; width: 540px; padding: 60px 50px 70px; background: var(--a); color: #14140c; font-size: 41px; font-weight: 650; line-height: 1.3; letter-spacing: -.02em; transform: rotate(3deg); box-shadow: 0 40px 80px rgba(0,0,0,.7); border-radius: 4px 4px 50px 4px; }
  .big { text-align: center; } .big svg { width: 400px; height: 400px; color: var(--a); filter: drop-shadow(0 0 60px rgba(var(--ac),.45)); } .big b { display: block; margin-top: 14px; font-size: 36px; }
  .zm { width: 666px; border-radius: 24px; box-shadow: 0 0 0 1.5px rgba(var(--ac),.4), 0 34px 80px rgba(0,0,0,.65); }
  .sl { aspect-ratio: 16/10; padding: 44px 50px; border-radius: 18px; background: #fff; color: #0b0b0b; display: flex; flex-direction: column; box-shadow: 0 40px 90px rgba(0,0,0,.7); } .sl small { font-size: 22px; color: #777; } .sl b { margin: auto 0; font: italic 900 84px/1 Saira; } .sl i { font-style: normal; font-size: 26px; font-weight: 600; color: #777; }`;
const mark = (h) => h.split('|').map((l) => l[0] === '*' ? `<span><em>${l.slice(1)}</em></span>` : `<span>${l.replace(/\*(.*)$/, '<em>$1</em>')}</span>`).join('');
const only = new Set((process.env.ONLY || '').split(',').filter(Boolean).flatMap((r) => { const [a, b = a] = r.split('-').map(Number); return Array.from({ length: b - a + 1 }, (_, i) => a + i); }));
(async () => {
  if (ALL.length !== 150) throw new Error(`${ALL.length} of them`);
  const tmp = path.join(__dirname, '.hundred.html');
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1.5 });
  fs.writeFileSync(tmp, `<!doctype html><meta charset="utf-8"><link href="https://fonts.googleapis.com/css2?family=Saira:ital,wght@1,900&family=JetBrains+Mono:wght@700&display=swap" rel="stylesheet"><style>${css}${more} h1 span:last-child { color: inherit; } h1 em { color: var(--a); font-style: inherit; }</style>` +
    ALL.map(([h, sub, right], i) => only.size && !only.has(i + 1) ? '' : `<div class="shot" id="n${i + 1}" style="--ac:${PAL[i % PAL.length]}"><div class="brand"><img src="${f('site/art/uplink-logo.webp')}"><i></i><span><b>Uplink</b><small>Private group chat and voice</small></span></div>
      <div class="copy"><h1>${starred(mark(h))}</h1><p class="sub">${starred(sub)}</p></div>${starred(right)}
      <div class="foot">${SETS[i % 4].map((k) => FACTS[k]).map(([a, n, t]) => `<div class="fact">${ic(a)}<span><b>${n}</b><small>${t}</small></span></div>`).join('')}<span class="url">uplinkmessenger.com</span></div></div>`).join(''));
  await page.goto('file://' + tmp);
  const bad = await page.evaluate(async () => {
    await document.fonts.ready;
    const wide = (e) => { const r = document.createRange(); r.selectNodeContents(e); return r.getBoundingClientRect().width; }, bad = [];
    for (const h of document.querySelectorAll('h1')) { let s = 104; do h.style.fontSize = `${s--}px`; while (Math.max(...[...h.children].map(wide)) > 690); if (s < 56) bad.push(`${h.closest('.shot').id} headline ${s}`); }
    for (const n of document.querySelectorAll('.st strong')) { let s = 330; while (wide(n) > 640) n.style.fontSize = `${s -= 4}px`; }
    for (const r of document.querySelectorAll('.row, .wh, .dl div span')) if (r.scrollWidth > r.clientWidth + 1) bad.push(`${r.closest('.shot').id} ${r.textContent}`);
    for (const r of document.querySelectorAll('.right')) if (r.firstElementChild.offsetHeight > 640) bad.push(`${r.closest('.shot').id} tall ${r.firstElementChild.offsetHeight}`);
    return bad;
  });
  console.log('too big:', bad.join(' · ') || 'none');
  await page.waitForTimeout(500);
  for (let i = 1; i <= ALL.length; i++) if (!only.size || only.has(i)) await page.locator(`#n${i}`).screenshot({ path: path.join(__dirname, 'hundred', `${String(i).padStart(3, '0')}.png`) });
  fs.unlinkSync(tmp);
  await browser.close();
})();
