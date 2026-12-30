# Wallet: coins sent to a friend from a chat

Matt, 2026-11-28: "Is it possible to make a plugin to enable a crypto wallet in app through wallet connect or metamask
or something with the ability to send crypto between friends within the app?", then: "Support Monad and Ethereum
sends, go ahead with this and call the plugin whatever wallet provider we use or just Wallet". Then, 2026-12-10:
"Remove Ethereum from the app since we're operating on monad, it will just confuse users so just support Monad, USDC
monad and Stardust": since then it is Monad alone ([Ethereum, Base and Solana, until 2026-12-10](#ethereum-base-and-solana-until-2026-12-10)).

## Built-in wallet on Monad

Open Wallet below your circles. The portfolio uses Monad mainnet, chain 143. The built-in wallet holds MON and SDUST.
Connected wallets can send MON and USDC. Incoming testnet cards remain text and cannot start mainnet payments.
Send and Withdraw show the recipient, amount and maximum network fee before approval. The built-in wallet rechecks
the selected account after approval. A missing submission response is reconciled by transaction hash before retrying.

Stardust stays in the linked wallet. The old in-app deposit and withdrawal steps have been retired.
See [Stardust on Monad mainnet](stardust-mainnet.md) for the import and the 90-day launch bonus lock.

Username checkout always uses mainnet. If the selected wallet needs MON, scan its receiving QR code or copy its
address and refresh the balance. To pay from another wallet, choose it before checkout approval. The WalletConnect
pairing QR code is private. Connecting alone cannot fund a wallet or make a purchase. The selected wallet will own
the name. The mint costs 1 MON plus gas and linking to a Uplink account requires a separate network fee.

## Reading the portfolio

The portfolio samples nine blocks across the selected hour, day, week or month. Each block gives the app the
time, token balances and available Pyth USD prices in a single read through Multicall3. The USD estimate combines
MON, USDC and the face value of USDm. Stardust stays in token units. If the app cannot price the full series,
the chart shows MON instead. A missing reading for a token leaves its trend unavailable.

**Balances** lists the current holdings separately. **Activity** shows net changes between daily samples.
Transfers within one interval can cancel each other out. Open MonadScan from Activity to see individual transfers.

After the first successful read, reopening the same range can show a saved chart immediately. Each entry belongs
to one Uplink identity, network, wallet address and time range. The chart shows the last sample time, keeps the
old graph visible during refresh and rejects saved readings over a day old. Native devices can restore history
from the device vault. The browser keeps history in memory for the current session. Refresh in Portfolio or
Balances to request new data. Transfer approvals, fees and available amounts never use chart data.

## Wallet chooser and Ledger over USB (development build)

Wallet offers the built-in wallet, WalletConnect and, on native desktop builds, a Ledger over USB.
**Remember this wallet** is off by default. With Ledger it remembers the account number, and asks
for fresh device confirmation on each visit. **Switch wallet** forgets the choice and closes
the current portfolio. WalletConnect sessions can still be managed separately in Settings.

### Checking a Ledger with no payment

1. Plug one device into the computer and unlock it. Open the Ethereum app on the device.
   [Ledger’s guide to Monad](https://support.ledger.com/article/monad-mon)
2. In Wallet choose **Ledger · USB**. Select the account number and connect. Account 1 uses
   `m/44'/60'/0'/0/0` and account 2 uses `m/44'/60'/1'/0/0`.
3. Compare the full address with the device display. Confirm the address and the local wallet
   sign-in message only if they match. Reject any transaction request during this step.
4. Check that the displayed MON balance belongs to the selected account. Switch wallets, try
   another account and reject the prompt. The chooser must stay open without a portfolio.
5. With **Remember this wallet** enabled, reopen Wallet. Check that the previous account number
   is selected and that opening the portfolio still requires the device.

The Rust core verifies a fresh message signature locally. This has no effect on Uplink sign-in,
chat payments or recovery. The app receives the public address after verification. Sending MON
and paying for a username each require their own review and device approval. Linking a name
requires another transaction. Cancel if the device cannot show what you are signing.

The automated tests use simulated USB, wallets and network responses. Device compatibility and
the prompts on real hardware still need a separate check.

## Premium usernames in Wallet and Profile

Open Wallet on Monad Mainnet. **My usernames** checks the active wallet against finalized ownership on two nodes. The collection stores a hash for each spelling. Uplink combines names already linked to the account with those seen on this device. If the verified balance is higher than the list, use **Find a username** and enter a missing spelling, including a gift received from another wallet. Choose a name to link it to the signed-in account.

**Register multiple usernames** accepts up to 32 entries separated by whitespace or commas. Invalid and protected entries stay out of checkout. The total covers distinct available names at 1 MON each before gas. The queue is a local preference scoped to the wallet and account. Checking a list sends lookups only. Open each review to request its own ten-minute hold, review the fee and approve the mint, then approve linking separately. You can stop and resume without authorizing any later name.

The directory allows one outstanding hold. A sealed hold for a confirmed mint can yield its slot to the next requested name. Only the directory’s own finalized index authorizes this. The three-attempt hourly limit applies to unpaid holds, and the overall ceiling is twelve starts per hour. The higher ceiling requires the updated relay. A delay in the index can briefly postpone the next reservation.

**Transfer** sends a gift to a Monad wallet address. Review the exact sender, recipient, contract and maximum gas charge. No sale payment or royalty applies to a gift. Transfer clears the listing and account link. The recipient needs the spelling to find the name and link it. Account access, messages, contacts and permissions stay with the sender. If confirmation is delayed, check the transaction hash before taking further action.

In **Profile → Registered usernames**, choose a linked name for display or select the original username to restore it. This change goes through the authenticated directory without a wallet transaction.

## Connected wallets

The **Wallet** plugin connects a wallet the person already has (MetaMask, Rainbow, Trust Wallet and any other that
speaks WalletConnect) and sends MON or USDC on Monad to a friend from the chat with them. **Uplink holds
no keys and no coins**: a transfer is asked of the person's wallet, which shows it and signs it once they approve it
there. Not released; **it has not yet been run against WalletConnect's real relay or a real wallet** (see
[What has and hasn't been tried](#what-has-and-hasnt-been-tried)).

| Part | Where | What |
| --- | --- | --- |
| The plugin | `lib/plugins/wallet.dart` | Its place in the Marketplace: off until added, what it adds, what it reaches |
| Chains, coins, addresses | `native/core/src/money/{chain,amount}.rs`, `lib/wallet/chains.dart` | Monad (143): MON and USDC on Monad; amounts as whole numbers; EIP-55 checksums |
| The wallet | `native/core/src/money/wallet.rs`, `lib/wallet/wallet.dart` | One connection a device, kept in the device's vault; connecting, sending, what waits for an answer |
| WalletConnect | `native/core/src/money/connect.rs` | Pairing, the session and requests, the sealing and the relay's token; the app holds the line to the relay |
| The cards as words | `native/core/src/money/cards.rs`, `lib/wallet/pay_card.dart` | An ask, an address, a payment: each a message anyone can read |
| Whether a card is true | `native/core/src/money/{shown,book}.rs`, `lib/wallet/payments.dart` | A payment looked up on its chain; friends' addresses and one's own |
| How a chain is asked | `lib/wallet/rpc.dart` | Through the relay, or straight |
| The pages and the cards | `lib/ui/wallet/` | `wallet_screen.dart` connecting, `wallet_send.dart` sending, `wallet_cards.dart` the cards and the +'s choices |
| In a conversation | `lib/ui/chat/thread.dart` (`_walletFriend`, `_walletCard`) | The + of a chat with a friend, and the cards drawn in both lists |
| The project id | `tool/build/telegram-defines.mjs` | `WALLETCONNECT_PROJECT_ID` given to a release as it is built |

## What it does

- **Marketplace › Wallet**, off until added. Its card has **Your wallet**, which opens the wallet's page.
- **Connecting.** The page makes a pairing and shows it three ways: a QR code (a wallet on another device scans it,
  which is how a computer is connected), **Copy the link** (any wallet takes one pasted into its WalletConnect field),
  and on a phone **Open MetaMask**, **Open Trust Wallet** and **Open Rainbow**, each that wallet's own https link. The
  wallet asks the person, and its approval turns the page into the connected one: the wallet's name and the address
  it shared on Monad.
- **In a chat with a friend by username**, a **wallet** sits in the message bar beside Stickers, and the composer's
  **+** gains **Send coins**, **Request coins** and **Share my wallet address**.
- **The wallet's panel** (Matt, 2026-11-28: "I'd like to have a physical wallet icon in the chatbar that shows stats
  like balances send request etc"; `lib/ui/wallet/wallet_panel.dart`): what the connected wallet holds of each asset,
  network by network, read from the chains as it opens (and again from its refresh button); **With Maya**, what has
  gone each way in this chat by asset, counted once a transfer from the payment cards the chain confirmed, with how
  many are still on their way; Maya's requests still to pay, each a press from paying; and **Send**, **Request**,
  **Share my address** and the wallet's settings.
- **Requests** (`WalletRequest`, `lib/ui/wallet/wallet_request.dart`): ask a friend for an amount of one asset. The
  card carries the asker's own address on that network, from their connected wallet, so the friend pays with a press:
  the send page opens with that asset, amount and address and nothing else to choose. The payment names the request
  (`r`), and the request's card then says it was paid. A request is a message: nothing is asked of any wallet by it.
- **A friend's address comes from the friend.** Send coins with no address held for them offers **Ask Maya for it**,
  a message in the chat. Their app draws it as a card they answer with a press, which sends an address card. An
  address is never typed and never looked up.
- **Sending.** A chain the friend's address is good on and this wallet has an account on, an amount, a note. Send asks
  once more with the amount, the name and the whole address; then the wallet is asked and the page waits ("Approve it
  in MetaMask"). On a phone the wallet is brought to the front by its own link. Approved, a payment card goes into
  the chat and the page closes.
- **A payment card says coins were sent only once the chain shows it.** Until then it says where it stands. A press
  offers the transfer's page on Monadscan.

## USDC, and keeping it on Monad

Matt, 2026-11-28: "Make sure we support USDC on Ethereum and Monad USDC with clear distinctions about how to deposit
each so we dont get confused"; 2026-12-10, Monad alone.

Two things can be sent (`WalletAsset`, `lib/wallet/chains.dart`): **MON** and **USDC on Monad**. The USDC is Circle's
own (developers.circle.com, USDC contract addresses), read from the chain on 2026-11-28: 6 places, symbol `USDC`, the
standard `Transfer` event.

| | Contract | Places |
| --- | --- | --- |
| USDC on Monad | `0x754704Bc059F8C67012fEd69BC8A327a5aafb603` | 6 |

**Why it gets confused.** USDC exists separately on many networks, and one 0x address receives on all of them, so "my
address" looks like enough. It isn't: USDC sent on Ethereum or Base stays there and never shows up as USDC on Monad;
moving it across takes a bridge. So:

- **USDC is never named without its network**, anywhere: `WalletAsset.label` is "USDC on Monad", and the send page's
  choices, its question before sending, the cards ("Maya sent you 25 USDC on Monad"), the toasts and the notes all use
  it. MON is named with it too ("0.05 MON on Monad"), so every amount reads the same way.
- **The send page** has **On Monad**: MON, and USDC on Monad. The amount's heading names what is chosen ("How much
  USDC on Monad"), and the last question says it again: "It goes to 0x… on Monad, as USDC on Monad".
- **The wallet's page has How to receive**: what the address receives, and what an exchange calls the network when
  withdrawing ("Monad"; an exchange that doesn't offer it can't send there). Under it: only coins sent on Monad
  arrive; tell whoever sends to choose Monad.
- **An address card says what it receives**: "Receives MON and USDC on Monad".
- **The fee.** USDC is a token: its transfer's fee is paid in MON, and the send page says so ("pays the network's fee
  in MON, so it needs a little MON too").

**Sending USDC** is a call to Monad's USDC contract, `transfer(friend, amount)`, carrying no coin; the wallet
works out its gas (on Monad, where the limit is what is charged: a contract call's use varies). An address that is
the contract itself is refused.

**A USDC card as words** names its contract, which must be exactly the app's, and its first line must say the same
token on the same network:

    I sent you 25 USDC on Monad.
    Wallet payment: {"c":143,"t":"0x754704Bc059F8C67012fEd69BC8A327a5aafb603","to":"0x…","tx":"0x…","v":"25000000"}

**A USDC card is confirmed** by the receipt holding that contract's own `Transfer` event to the card's address for
exactly its amount, deep enough (the same depths as below). It is read from the event, not from who made the call, so
a transfer made through a contract wallet (a Safe, a smart account) confirms too, which a plain coin's can't.

## Why a plugin of the app's own

A pack from the Marketplace is data: no network, no screens, no code (docs/plugin-guides/marketplace.md). A wallet needs all three,
so this is compiled in, as Spotify and Notion are, and added like any other.

## Why WalletConnect, and why written here

The person keeps their wallet; the app keeps none. WalletConnect is the one protocol nearly every wallet speaks, it
returns the transfer's hash (a payment link does not), and it works the same on a phone (a link) and a computer (a
code).

Its official Flutter kit would bring a tree of packages and native plugins into every build. The app adds none for
it: `native/core/src/money/connect.rs` is written on the core's own ciphers and the app's own WebSocket
(`lib/net/hub_link.dart`).

### The protocol, as built

From specs.walletconnect.com (2.0: Relay server RPC, Crypto envelopes, Relay client auth, Pairing URI, Sign RPC
methods) and WalletConnect's own clients, read 2026-11-28.

- **The relay**: `wss://relay.walletconnect.org/?auth=<token>&projectId=<id>&ua=<kind>` and one of `packageName`
  (Android), `bundleId` (iPhone) or `origin` (a computer), each with the app's id. The token is a JWT (EdDSA) signed
  by a key this install makes once: `iss` its `did:key`, `sub` 32 random bytes a connection, `aud` the relay,
  dated a minute back, good for a day.
- **Asked of the relay**: `irn_subscribe`, `irn_batchSubscribe`, `irn_unsubscribe`, `irn_publish` (`topic`,
  `message`, `ttl`, `tag`, `prompt`) and `irn_batchFetchMessages`. It asks `irn_subscription`, answered `true` with
  its own number digit for digit (the relay's numbers can be longer than a 64-bit integer).
- **An envelope**: base64 of `0 | nonce(12) | sealed`, ChaCha20-Poly1305 under the topic's key, no extra data. Kind 1
  (`1 | sender's key(32) | nonce | sealed`) is read, never written. A topic is the SHA-256 of its key.
- **Pairing**: `wc:<topic>@2?expiryTimestamp=…&relay-protocol=irn&symKey=…`. The proposal (`wc_sessionPropose`, tag
  1100, five minutes) has nothing required and, optional, `eip155` with the one chain `eip155:143`, the methods
  `eth_sendTransaction` and `personal_sign` (the VPN's sign-in), and the events `chainChanged` and `accountsChanged`. The wallet's answer carries its
  public key; the session's key is HKDF-SHA256 (no salt, no info) of the X25519 secret. `wc_sessionSettle` on the
  session's topic is answered `true` (tag 1103).
- **A request**: `wc_sessionRequest` (tag 1108, five minutes, `prompt`), `{request: {method, params, expiryTimestamp},
  chainId}`. The answer has the same number: a result, or an error (4001 and 5000 to 5003 are the person saying no).
- **From the wallet**: `wc_sessionDelete`, `wc_sessionUpdate`, `wc_sessionExtend`, `wc_sessionPing` and
  `wc_sessionEvent` are each answered. A session lasts a week; once less than half is left the app asks to extend it.

WalletConnect's newest clients publish the proposal and the approval through relay methods of their own
(`wc_proposeSession`, `wc_approveSession`). This uses the long-standing way, a subscription and a publish, which the
relay keeps for the many sites on older clients. A wallet on the newest client is expected to work with it, since the
relay turns its approval into the same two messages; that is one of the things not yet tried.

### The project id

The relay takes no connection without a **project id**: 32 hex digits, made once and free at
[dashboard.reown.com](https://dashboard.reown.com). It is public where it is used, but it is Matt's project, so it is
kept out of the repository as the Telegram and KLIPY keys are:

    ~/.config/ghostmessaging/walletconnect.env
    WALLETCONNECT_PROJECT_ID=0123456789abcdef0123456789abcdef

`tool/build/telegram-defines.mjs` hands it to a release as `--dart-define=WALLETCONNECT_PROJECT_ID=…`. For a run from
source: `flutter run --dart-define=WALLETCONNECT_PROJECT_ID=…`. A build without one says "Wallet connections aren't
set up in this build of Uplink" and dials nothing.

If the project is given an allowlist in the dashboard, it must name `com.infamousvague.ghostmessaging` (Android's
package and the iPhone's bundle) and `com.infamousvague.ghostmessaging.mac`, or be left empty. Windows and Linux are
built elsewhere (GitHub Actions) and need the define added to their builds.

## The cards

A message between friends is words, kept and copied to one's other devices as words, so each card is words: a first
line anyone can read, in a build without the plugin or from before it, and a last line for the app.

    What's your wallet address? I'd like to send you some coins.
    Wallet ask: 1

    My wallet address is 0x5aAeb6053F3E94C9b9A09f33669435E7Ef1BeAed.
    Wallet address: {"a":"0x5aAe…","c":[143]}

    I sent you 0.05 MON on Monad.
    for the pizza
    Wallet payment: {"c":143,"to":"0x5aAe…","tx":"0x…","v":"50000000000000000"}

    I'm asking for 25 USDC on Monad.
    concert tickets
    Wallet request: {"c":143,"id":"a1b2c3d4e5f60718","t":"0x7547…","to":"0xMine…","v":"25000000"}

A payment that answers a request also carries `"r"` with the request's `id`.

A card is the whole of a message or no card. The line a person reads must say what the line for the app says (the
same coins on the same chain, the same address), or the message is words. They are drawn only in a chat with one
friend by username, on a device that writes to them itself (`_soulsFriend`), and drawn whether or not the plugin is
added: without it, as what the friend says, with nothing asked of any chain.

**An address names its chains.** `c` is the chains the wallet shared that address on. A contract wallet's address can
be someone's on one chain and nobody's on another, so coins are offered only on a chain the owner named.

**Whose address.** A friend's is the newest address card they sent in the sealed chat with them, kept by their
Uplink id (`WalletBook`, `wallet_book`) as the card is drawn. Nothing checks that the friend controls it: it is their
word, in a conversation only they can write in.

## When a payment card is true

Anyone can write "I sent you 0.05 MON". `Payments` asks the chain (`eth_getTransactionByHash`,
`eth_getTransactionReceipt`, `eth_blockNumber`), every few seconds while a card is on screen and its transfer is new:

| State | The chain says | The card says |
| --- | --- | --- |
| confirmed | That hash carried those coins straight to that address, went through, and is deep enough | "Maya sent you 0.05 MON" |
| pending | Not in a block yet, or not deep enough | "On its way" |
| failed | In a block, and it did not go through | "Not sent. No coins moved." |
| unmatched | A transfer of that hash that does not show those coins going to that address, in itself or in its calls | "Not confirmed … look at it on Monadscan" |
| missing | Nothing of that hash, after ten minutes of asking | "Not confirmed … no such transfer" |
| unknown | The chain could not be reached | "Checking" |

Deep enough is three blocks on Monad (about a second, past its finality).
What is confirmed is kept (`wallet_paid`), so a card is looked up once a device.

**Smart accounts.** A coin sent from a contract wallet (a Safe, a smart account) moves inside a call, not in the
transfer itself. MetaMask sends this way on Monad: a relayer's transfer to its Delegation Manager, carrying 0 MON,
whose calls reach the account, which pays (Matt's first real sends, 2026-11-29, all read "Not confirmed" for this).
So where the transfer doesn't carry the coins itself, the chain's call tracer is asked (`debug_traceTransaction` with
`callTracer`), and the card is confirmed where a call that went through, under none that failed, carried exactly
those coins to that address. Monad's own servers offer the tracer.

**What this cannot tell.** Where no server of the chain offers a tracer, a smart account's card reads as unmatched,
and some such wallets answer with a hash that is not a transfer's at all, which reads as missing. Either way the
coins may have moved. The card says only that it is not confirmed and offers the explorer; it never says a payment
is false.

**Who is believed.** The chain is read through public servers (`WalletChain.rpc`: Monad's own), the next where one
fails. Their answers are taken as they come: the app runs no node and
checks no proofs.

## The chains

| | Monad |
| --- | --- |
| Chain | 143 (`eip155:143`); its test network, 10143, is the built-in wallet's and Stardust's, and is not asked of a connected wallet |
| Coin | MON, 18 places |
| Explorer | monadscan.com |
| Gas | The limit is what is charged, so a transfer to an address with no code asks for exactly 21,000; to a contract the wallet works it out |

Amounts are whole numbers of the smallest unit (`BigInt`) everywhere, never a double. What is typed takes one "." or
"," before the decimals and nothing else, and what is about to be sent is shown back exactly before it goes.

## What is kept, and who is told what

- **The device's vault** (`secretKeep('wallet')`: Android's vault, the Keychain): the key this install signs in to the
  relay with, the session (its topic and key, the wallet's name, the accounts it shared), and transfers asked for and
  not yet answered. Never in the preferences, never synced: each device connects a wallet of its own.
- **The preferences**: `wallet_book` (friends' addresses), `wallet_mine` (addresses this account shared),
  `wallet_paid` (payments found true). The plugin's switch syncs across the account's devices as every plugin's does.
- **WalletConnect's relay** (Reown) sees this device's internet address, the project id, and topics with sealed
  messages it cannot read. It is dialled only while the wallet's page or the send page is open, or an answer is
  waited for.
- **Monad's public servers** see this device's internet address and what is asked: a transfer's hash, or the
  person's own address for what it holds.
- **A friend** who is sent an address holds it for good, and anyone with an address can see what it holds and every
  transfer it has made. Sharing asks first, with the address in full.

**A request the wallet has not answered** is kept, so an approval given after the page stopped waiting, or while the
app was closed, still writes its card when the answer is heard (within the five minutes a request is good for).

## Where it works

- **Android, iPhone**: a wallet is another app, opened by an https link (the app opens nothing else:
  `Arriving.openLink`). Coming back to Uplink is by hand.
- **Mac, Windows, Linux**: the code is scanned with the wallet on a phone, and each transfer is approved there.
- **A browser** (`satellite.im/app`): not yet. Its page's policy allows no connection to the relay or the chains
  (`tool/release/deploy-site.mjs`, `APP_CSP`), and widening it is a decision of its own. The plugin says it can't connect.
- **A computer paired with a phone** that shows the phone's conversations leaves this to the phone (`Sms.ownNetwork`).

## What has and hasn't been tried

Tried, in tests, against stand-ins that keep to the protocol as specified (`test/support/wallet_harness.dart`):

- `native/core/src/money/tests/connect.rs`: the sealing and the relay's token, held to recordings; and the protocol, with a
  relay and a wallet written for it.
- `test/wallet/wallet_connect_test.dart`: pairing and what it asks for, a refusal, a wallet with no account on Monad, the session
  kept and read back, a transfer approved, refused and answered late or while the app was closed, a line that drops
  while the person is in their wallet, the wallet ending the session.
- `test/ui/wallet/wallet_cards_test.dart`: amounts, checksums, the three cards as words, each payment state, the address book.
- `test/ui/wallet/wallet_ui_test.dart`: the pages, the cards, and a conversation with the plugin added and not added
  (`build/shots/wallet-*`).

Not tried: **the real relay and a real wallet.** The stand-ins were written from the same reading of the
specification as the client, so a misreading would pass both. Before a release, with a project id in place:

1. Connect MetaMask on a phone from the Mac (the code) and from Android (the link).
2. Send a small amount of MON and of USDC on Monad to a second account, and see both cards confirm.
3. Say no in the wallet; let a request run out; disconnect from the wallet's side.

## Before it ships

- **The stores.** Apple allows wallet features only from an app published by an organisation, and both stores have
  rules for crypto. Connecting to an outside wallet is the lightest case, and it still needs reading against the rules
  as they stand.
- **Law.** Never holding keys or funds keeps this out of most money-transmitter rules, but that differs by country
  and wants someone qualified to say so.

## Not yet

- Tokens beyond USDC on Monad. Other networks were offered and taken out (below): each is another way to be confused.
- A page in the public docs (`website/docs/pages/`), the words in other languages, and an icon of its own (it wears the
  coin: a new one needs the icon packs fetched, `tool/icons/phosphor.mjs`).
- Android opening any installed wallet through the `wc:` scheme, in place of the three named.
- The browser.

## Ethereum, Base and Solana, until 2026-12-10

From 2026-11-28 the plugin also sent ETH and USDC on Ethereum, and from 2026-12-03 ETH and USDC on Base and SOL and
USDC on Solana (Matt: "crypto sends in chat", with "Solana (SOL + USDC), Base"; Solana's transfers were built here,
in `solana.dart` beside the other chains). On 2026-12-10 they were taken out, that file too, the app being on Monad ("it will just confuse users
so just support Monad, USDC monad and Stardust"): a wallet is asked for Monad alone, and an Ethereum-only wallet is
let go as one with nothing on Monad.

What older builds wrote is still read where it can be:

- **An address card** naming Ethereum or Base beside Monad, or carrying a Solana address (`s`, "My wallet address is
  0x…, and 5Q54… on Solana."), is read for its Monad part; one that names no Monad is words. Friends' addresses kept in
  `wallet_book` by an older build are read the same way.
- **A payment or a request** on Ethereum, Base or Solana is words: what the friend wrote, nothing asked of any chain.
