// The gallery and the site are rendered from the same list.
export const concepts = [
  {
    id: 'orbit', title: 'Orbit', tone: '#9feaff', ink: '#965011',
    intro: 'Switch between a group chat, a voice space and shared files in a desktop preview.',
    tag: 'Free, open-source messenger', heading: 'Private chat for <em>your crew.</em>',
    lead: 'Give your friends a place to talk, jump into a video call and share full-size files. Uplink encrypts it all on your device.',
    action: ['message-circle', 'Try live chat', '#live'], first: 'voice',
  },
  {
    id: 'signal', title: 'Signal', tone: '#8ffadf', ink: '#924d13',
    intro: 'Explore a flight through an aurora with shortcuts to chat, calls and file sharing.',
    tag: 'Uplink Messenger', heading: 'Private chat.<br><em>Full quality.</em>',
    lead: 'Call friends in up to 4K, send the original video and keep the conversation between you. Free on mobile, desktop and web.',
    action: ['phone', 'Try a call', '#call'], first: 'share',
  },
  {
    id: 'studio', title: 'Studio', tone: '#ffc7a3', ink: '#03614a',
    intro: 'Play a sample mix and adjust individual tracks with sounds from Uplink’s soundboard.',
    tag: 'Voice & video', heading: 'Group calls<br>in <em>stereo.</em>',
    lead: 'Talk at up to 510 kb/s in stereo. With everyone’s permission, Uplink records each voice on a separate track you can mix later.',
    action: ['mic', 'Try a call', '#call'], first: 'voice',
  },
  {
    id: 'pocket', title: 'Pocket', tone: '#ffb5c4', ink: '#962748',
    intro: 'Try the app’s astronaut stickers in a private sample conversation.',
    tag: 'Uplink for friends', heading: 'Group chat<br>with <em>feeling.</em>',
    lead: 'Send stickers and voice notes, plan movie night or call the whole group. Your chats with friends stay encrypted end to end.',
    action: ['message-circle', 'Try live chat', '#live'], first: 'messages',
  },
  {
    id: 'inbox', title: 'Switchboard', tone: '#95ceff', ink: '#195590',
    intro: 'Filter a mixed inbox by network and open conversations without signing in.',
    tag: 'Connected accounts', heading: 'Your chats.<br><em>One inbox.</em>',
    lead: 'Read and reply to Telegram, Discord and Slack alongside your Uplink chats. Available networks depend on your device.',
    action: ['network', 'Check support', '/docs/networks/'], first: 'inbox',
  },
  {
    id: 'cinema', title: 'Screening Room', tone: '#ffba84', ink: '#934116',
    intro: 'Start a private screening and scrub through a space slideshow with a sample watch party.',
    tag: 'Watch together', heading: 'Movie night in <em>group chat.</em>',
    lead: 'Pick a video from your circle’s files during a call. When you pause, it pauses for everyone watching.',
    action: ['film', 'Set up a screening', '/docs/watch-together/'], first: 'share',
  },
  {
    id: 'gravity', title: 'Gravity', tone: '#8fe8fc', ink: '#125883',
    intro: 'Move around a spatial voice room to see which friends come into earshot.',
    tag: 'Open spaces', heading: 'A voice chat you can <em>walk around.</em>',
    lead: 'Move closer to hear a friend. Step away and their voice fades. Your whole group can have several conversations in one call.',
    action: ['headphones', 'Explore spaces', '/docs/open-spaces/'], first: 'spaces',
  },
  {
    id: 'workshop', title: 'Workshop', tone: '#fbda81', ink: '#825200',
    intro: 'Explore built-in plugins, play sound effects and see how captions and translations work.',
    tag: 'Uplink plugins', heading: 'Make the chat <em>yours.</em>',
    lead: 'Add live captions to a call, play sounds with friends or watch a film together. Choose the tools you want in your messenger.',
    action: ['puzzle', 'Explore plugins', '/docs/plugins/'], first: 'notes',
  },
  {
    id: 'contact', title: 'First Contact', tone: '#8df2bb', ink: '#046244',
    intro: 'Enter the real public Alpha Testers chat straight from the phone on the homepage.',
    tag: 'Public chat · Alpha Testers', heading: 'Say hello<br>in <em>live chat.</em>',
    lead: 'Choose a name and post to the public Website space. People here and in the app can read your message.',
    action: ['phone', 'Try a private call', '#call'], first: 'messages',
  },
  {
    id: 'atlas', title: 'Atlas', tone: '#a9ceff', ink: '#22588e',
    intro: 'Browse real app screens by task, from planning a trip to starting a group call.',
    tag: 'Inside Uplink', heading: 'One messenger.<br><em>Your whole circle.</em>',
    lead: 'See how a group of friends can use Uplink to share plans, keep notes and talk in private.',
    action: ['message-circle', 'Try live chat', '#live'], first: 'spaces',
  },
];

export const screens = {
  voice: ['headphones', 'Group calls', '21-hangout', 'Talk face to face', 'Start with voice, turn on video or share your screen. Friends can join the call right from the space.', 'calls'],
  messages: ['smile', 'Stickers', '4-stickers-uplink', 'Send a sticker', 'Open the sticker picker in a chat and choose a reaction from the Uplink pack.', 'texts'],
  spaces: ['users', 'Spaces', 'space-groups', 'Give every topic a room', 'Create separate spaces for games, study sessions and movie nights. See who’s in voice before you join.', 'spaces'],
  notes: ['file-text', 'Notes', 'notes-phone', 'Keep a list for later', 'Save a packing list, dates and links together in a note. Use Markdown for headings, tables and checklists.', 'notes'],
  inbox: ['message-circle', 'Inbox', '16-inbox-list', 'Reply across networks', 'Connect accounts on supported devices. Messages go directly between your device and each network.', 'networks'],
  share: ['share-2', 'Invites', 'circle-welcome-space-phone', 'Bring your group along', 'Share a circle invite with friends. Welcome them in a common space and set who can post in each room.', 'circles'],
};
export const number = i => String(i + 1).padStart(2, '0');
export const icon = id => `<svg class="rd-icon" aria-hidden="true"><use href="/docs/icons.svg#${id}"/></svg>`;
export const face = (n, name = '') => `<img class="rd-face" width="40" height="40" src="/design/faces/${n}.jpg" alt="${name}">`;
export const sticker = (n, name = '') => `<img class="rd-sticker" width="100" height="100" src="/design/stickers/${n}.webp" alt="${name}">`;
export const faces = () => `<span class="rd-faces">${face(0,'Maya')}${face(6,'Jo')}${face(4,'Sam')}</span>`;

