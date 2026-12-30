# Building a username marketplace

Start with the [portable author kit](../../packages/uplink_plugin_kit) to put a username search field in the Messages header. Use the [Flutter SDK](../../packages/uplink_plugin_sdk) if you need a listings page, prices or an inventory of names. Custom Flutter code goes through app review and ships in the client.

The [username portal](https://uplinkmessenger.com/usernames/) uses Monad mainnet (chain ID 143) for wallet proofs. It can check a name or hold it for ten minutes. It cannot spend money. In Uplink, signed-in holders can review registration in their Uplink wallet and separately approve linking the name. Always handle a disabled directory, inactive registrar or unsupported wallet by keeping payment controls unavailable. The plugin SDK does not grant direct custody or signing access.

## Showing a registered name

Uplink renders a filled check beside a registered handle using the active theme’s `app-accent` and `app-on-accent` colors. The check applies only to the exact account and alias confirmed by the official directory. An account can have multiple registered aliases. The check confers no identity, phone, publisher or admin verification.

A plugin cannot award the check. Keep usernames as plain text, including any suffix. Never add a check to a listing from a seller’s profile, wallet signature, cached search or receipt. Uplink hides a check when the binding expires, changes or cannot be verified.

## Which name is for sale?

A free handle includes a stable four-digit tag. Two people can use `@maya#1023` and `@maya#2048`. Preserve all four digits, including leading zeros, in display, lookup and storage. Only the premium collectible holder can bind and use `@maya` without the tag. A buyer acquires that one premium alias. The free handles and the identities behind them stay separate.

When a user enters a tagged handle in a collectible search, explain the difference and wait for them to enter the bare name themselves. Never strip a tag to create a search, checkout request, QR code or mint target. The registration directory makes the final eligibility decision.

Existing holders have **90 days of mint priority from activation**. During this period unclaimed names are closed to public registration. Treat a directory `priority` response as closed. Show no public checkout or wallet prompt. When the window expires, free names gain a stable four-digit suffix. The original account retains its upgrade rights. Only unclaimed names open to public registration. Always query the directory again before offering a reservation.

## Build a searchable plugin

Run these commands in the author kit.

```sh
dart pub get
dart run bin/uplink_plugin.dart init namefinder namefinder.json --template=usernames
dart run bin/uplink_plugin.dart check namefinder.json
dart run bin/uplink_plugin.dart build namefinder.json namefinder.uplinkplugin
```

Open **Settings → Developer → Plugins in development** and load the generated file. **Try it** checks the layout and lets you type a name. Preview and development installs cannot query the directory. A signed, installed and enabled package adds a host-controlled **Look up in Uplink** button. Uplink opens its own page with the typed name. Disabling, replacing or withdrawing the package invalidates that handoff.

For example, enter `maya` to check the premium name. The starter emits this part of the `uplink-plugin/1` manifest.

```json
{
  "permissions": ["ui.tool", "usernames.open"],
  "rules": {
    "tool": {
      "slots": ["list.header"],
      "inputs": {"name": "Username"},
      "lines": {"Search for": [["read", "name"], ["trim"]]},
      "usernames": {"input": "name"}
    }
  }
}
```

The `input` key must refer to a declared text field. Uplink uses what the person typed regardless of computed lines, local state or button labels. The package cannot supply a URL, recipient, transaction, chain or wallet. No clipboard or call permissions can accompany this tool. No search result, chat, account ID, balance or wallet data flows back into the program.

Use your own package ID and artwork. Supply a developer name, support contact, PNG icon and the first compatible client version as `minApp` before submission. Run `build` with `--submission` and submit those exact bytes for review once a compatible client ships. The relay checks the envelope. The core checks the field, slot and exact permission set during review and installation. Older clients reject unknown capabilities.

## Build a custom Flutter marketplace

See the [typed contract](../../packages/uplink_plugin_sdk/lib/username_marketplace.dart), [example](../../packages/uplink_plugin_sdk/example/username_marketplace.dart) and [host adapter](../../lib/plugins/username_marketplace.dart). Implement against an injected `UsernameMarketplace`. For a prototype, provide a fake implementation and pass it into `MarketplaceExample`. The regular `PluginHost` and portable runtime have no implicit access. A distribution must explicitly bind a reviewed integration to its own account session, network, native confirmation UI and settlement service.

| Method | Data or action |
| --- | --- |
| `lookup(name)` | Public premium availability and an optional listing. Treat null or an unsupported status as unavailable. A failed check never establishes eligibility. |
| `mine()` | The names the person approves sharing on this request, including bound and primary flags. Null means nothing was shared. An empty list means no names were selected. |
| `request(UsernameIntent.reserve(name))` | Ask for an expiring checkout hold. |
| `request(UsernameIntent.mint(name, price))` | Ask Uplink to verify the hold, eligibility and current MON quote before issuing a mint request. |
| `request(UsernameIntent.bind(name))` | Ask to associate an owned alias with the current Uplink identity. |
| `request(UsernameIntent.primary(name))` | Ask to select a bound alias as the primary username. |
| `request(UsernameIntent.gift(name))` | The sender chooses the recipient in the native review. |
| `request(UsernameIntent.list(name, price, expiresAt))` | Suggest a sale with an exclusive deadline. The host selects and shows any buyer restriction. |
| `request(UsernameIntent.cancel(listing))` | Cancel the displayed listing revision. |
| `request(UsernameIntent.buy(listing))` | Buy the exact displayed revision and price. Ownership, seller proceeds and the Uplink fee settle together. |

Pass the saved listing object from the price the person saw. Show the canonical username, network, gross price, Uplink fee, seller proceeds, recipient, estimated gas and expiry before approval. A changed owner, price, buyer restriction, revision or expired deadline requires a fresh quote. A pending submission can still fail. After an unavailable response, refresh before offering a retry. Only confirmed settlement should change the displayed owner.

The host adapter accepts separate grants for lookup, sharing selected names and reviewing a change. It serializes prompts and checks the grant again after awaits. Bind the grant to one account, wallet, network and plugin generation. In the native service, recheck that grant and the exact reviewed terms immediately before signing. Reject unsupported actions and stale quotes. Never accept transaction bytes, arbitrary wallet prompts or a network endpoint from a package.

## Bulk registration

A reviewed Flutter integration can receive a separate [UsernameRegistrations](../../packages/uplink_plugin_sdk/lib/username_marketplace.dart) service. The [example](../../packages/uplink_plugin_sdk/example/username_marketplace.dart) prepares the list, opens the Wallet queue and reads progress. A portable tool retains only its existing username lookup handoff.

| Flutter method | Local API method | Result |
| --- | --- | --- |
| `prepare(names)` | `usernames.prepare` | Canonical names, duplicate count and `totalWei` as a decimal string over JSON. No network lookup, hold or payment. |
| `register(names)` | `usernames.register` | Opens a native review and returns a temporary ticket, `closed` and a map of name to state. |
| `progress(ticket)` | `usernames.progress` | A fresh snapshot of that review. No wallet address, identity, balance, signature or unrelated names. |

Send a JSON object with only `names` (1–32 strings, one name per entry) or `ticket` for progress. Repeated names count toward the input limit. The core rejects the entire list for a protected or malformed name, strips @ and normalizes and deduplicates before pricing. Uplink checks availability only after the person reviews the request and taps **Check availability**. The request stays separate from the saved Wallet queue. Each hold starts at individual checkout. The user reviews the price and gas per mint, then may separately approve linking.

Only one review can be open. A new request replaces the previous ticket for that client. Tickets are in memory for up to one hour. Stop polling on closure, denial, expiry, sign-out or a missing ticket. A name can be `queued`, `ready`, `unavailable`, `paused`, `skipped`, `pending` or `registered`. Only `registered` confirms a mint during this review. Closing a screen does not cancel a submitted transaction. Check Wallet before retrying an uncertain result. An existing registration found during lookup never counts as a new mint.

For [TypeScript automation](https://github.com/UplinkMessenger/sdk/blob/main/js/examples/register-usernames.mjs), run a trusted script locally with the full API token from Settings → API and Uplink open and unlocked. The API and SDK changes require matching source builds until released. Keep the token out of websites, logs and source control. The app rejects agent grants, Wi-Fi clients and relay requests for these methods. On a device without the local API, use the Wallet queue directly.

For a compiled integration, create one [UsernameRegistrationHost](../../lib/plugins/username_registrations.dart) per approved client. Capture the account and the current grant generation in `bind`, reject denied requests and invalidate the grant on revocation. In `present`, push the built-in `WalletEntry(registration: review)` and return its route future. Keep the review object private to the host.

## Checkout and transfer rules

- A checkout hold lasts ten minutes. Retrying does not extend it. Expiry releases the hold. A hold gives no ownership or right to message as that name.
- A signed-in user can start in Uplink. A portal visitor can prove control of a wallet for a reservation. A wallet-only reservation gives no access to an existing Uplink account.
- One wallet can hold several premium aliases. A person can choose one bound alias as primary. A transfer clears the old binding. The recipient must prove control and bind the name to their own identity. The original account keeps its messages, verification, contacts, keys and permissions.
- Wallet ownership and sales can be public on-chain. The [existing username record](../payments/onchain-usernames.md) has a different privacy model. Its identity key rotation must never be used for a sale.

## Monad mainnet terms

Target chain ID **143**. Keep all live payment controls disabled until the host verifies the network, deployed contracts, accepted tokens and registrar activation. A testnet hold neither authorizes a mainnet transaction nor establishes mainnet ownership.

| Operation | Amount and fee |
| --- | --- |
| Mint | **1 MON plus gas**. USDC is for resale only. |
| Uplink sale | The buyer pays the listed gross amount in MON or USDC. Uplink deducts **3%** and pays the seller the remainder. |
| External sale | ERC-2981 quotes a 3% royalty. An external marketplace decides whether to honor it. Never add a second royalty to an Uplink settlement. |
| Gift | No sale price or Uplink fee. Network gas can apply. |

For a **100 USDC** Uplink sale, display **3 USDC** in fees and **97 USDC** in seller proceeds. The buyer pays **100 USDC** plus applicable network gas. Use the host's confirmed quote. The planned contract rounds the fee down to whole base units and requires at least 34 base units per sale.

Use `BigInt` for base units and revisions. One MON is `1000000000000000000` units and one USDC is `1000000` units. Encode large integers as decimal strings across JSON boundaries. Stardust is outside the supported payment set.

## Exercise the boundaries

```sh
# From the author kit
dart test test/username_tool_test.dart

# From the app with matching core and kit
flutter test --no-pub test/plugins/username_marketplace_test.dart test/plugins/username_tool_test.dart test/plugins/username_registrations_test.dart

# From services/relay
dart test test/market_pack_test.dart
```

Include distinct tagged handles sharing a base, tagged input rejected by collectible search, priority before and after day 90, disabled mainnet checkout, declined consent, stale listings, account changes during confirmation and delayed settlement in your test fixtures.
