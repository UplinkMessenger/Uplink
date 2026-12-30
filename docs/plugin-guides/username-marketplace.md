# Building a username marketplace

Start with the [portable author kit](../../packages/uplink_plugin_kit) to put a username search field in the Messages header. Use the [Flutter SDK](../../packages/uplink_plugin_sdk) if you need a listings page, prices or an inventory of names. Custom Flutter code goes through app review and ships in the client.

The [username portal](https://uplinkmessenger.com/usernames/) uses Monad mainnet (chain ID 143) for wallet proofs. It can check a name and request a ten-minute hold when the directory permits it. It cannot spend money. In Uplink, signed-in holders can review registration in their Uplink wallet and separately approve linking the name. Always handle a disabled directory, inactive registrar or unsupported wallet by keeping payment controls unavailable. The plugin SDK does not grant direct custody or signing access.

## Showing a registered name

Uplink renders a filled check beside a registered handle using the active theme’s `app-accent` and `app-on-accent` colors. The check applies only to the exact account and alias confirmed by the official directory. An account can have multiple registered aliases. The check confers no identity, phone, publisher or admin verification.

A plugin cannot award the check. Keep usernames as plain text, including any suffix. Never add a check to a listing from a seller’s profile, wallet signature, cached search or receipt. Uplink hides a check when the binding expires, changes or cannot be verified.

## Which name is for sale?

A free handle includes a stable four-digit tag. Two people can use `@maya#1023` and `@maya#2048`. Preserve all four digits, including leading zeros, in display, lookup and storage. Only the premium collectible holder can bind and use `@maya` without the tag. A buyer acquires that one premium alias. The free handles and the identities behind them stay separate.

When a user enters a tagged handle in a collectible search, explain the difference and wait for them to enter the bare name themselves. Never strip a tag to create a search, checkout request, QR code or mint target. The registration directory makes the final eligibility decision.

A bare name uses 3–20 ASCII letters, digits, periods or underscores. The first character must be alphanumeric and adjacent periods are invalid. Uplink normalizes case and a leading `@`. All-digit names such as `749` pass the spelling check. The Rust core protects official and moderated names. Uplink's directory also enforces reserved names, existing claims and active holds. Never infer availability from spelling alone.

The **90-day priority window** protects original bare-name holders. A tagged account sharing a spelling does not gain an exclusive claim. Existing holders can use single-name checkout. Signed-in users can request a ten-minute hold and mint an unoccupied secondary name during the window. Wallet-only public mints wait for the window to close. After day 90 a free handle gets a stable suffix and the original account keeps its upgrade rights. Always query the directory. A `priority` response closes checkout for that request.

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

## Open the Stardust marketplace

A reviewed Flutter integration can request an optional [`UsernameStardustMarket`](../../packages/uplink_plugin_sdk/lib/username_marketplace.dart). The [host](../../lib/plugins/username_stardust.dart) grants discovery and opening separately. For example, call the following function from a **View offer** button. The person reviews each action in Uplink Wallet.

```dart
Future<bool> viewOffer(UsernameStardustMarket market, String name) async {
  final policy = await market.capabilities();
  if (policy == null || !policy.deploymentConfigured) return false;
  return market.open(name, selling: false);
}
```

| Flutter SDK | Local API | Meaning |
| --- | --- | --- |
| `capabilities()` | `usernames.stardust` with `{}` | Reads this build’s policy. `deploymentConfigured` means it has a complete deployment pin. `requiresLiveCheck` is always true. |
| `open('maya', selling: false)` | `usernames.market` with `{"name":"maya","selling":false}` | Asks Wallet to show the offer for @maya. Set `selling` to true for seller controls. |

The local API requires the device’s master token on loopback. Agents, LAN clients and relay callers have no access. The host omits these methods from App Store builds and refuses them where Stardust spending is disabled. A portable package retains its separate `usernames.open` lookup handoff.

Policy fields include `chainId` (143), `currency` (SDUST), `decimals` (18), `registrationUnits`, `minimumSaleUnits`, `saleFeeBps` (300) and `sponsoredGas` (true). JSON amounts are decimal strings in base units. Wallet checks the deployment, linked built-in wallet, available funds, listing and sponsor capacity separately. A configured build can still be offline or have no sponsor capacity.

An SDK result of `true` or the API response `{"opened":true}` acknowledges the handoff only. No price, recipient, transaction data or signing instruction is accepted. The integration receives no wallet address, balance, signature, purchase result or listing outcome. Existing MON registration quotes and the MON/USDC listing feed remain separate. For an unregistered name, use the native registration flow and let the person select Stardust when eligible.

## Active listings and market activity

Request a separate `UsernameMarketFeed` from the reviewed app integration. The [directory adapter](../../lib/plugins/username_market_directory.dart) reads the official Uplink relay's `premiumMarket` index. The [host](../../lib/plugins/username_feed.dart) checks permissions, page limits and event structure. These reads require a compatible relay with the index enabled. A disabled or unavailable source returns null. Portable packages retain their lookup handoff.

The host can inject a service into the compiled Flutter plugin with the following setup. Replace the generation object whenever the client, account, relay or grant changes. Leave `sharedNames` out unless the person has explicitly approved those exact names for this client and scope.

```dart
final UsernameTokenFeed feed = usernameMarketFeed(
  generation: (scope) => session.deviceActive && permitted(scope) ? currentGeneration : null,
  sharedNames: (scope) => explicitlySharedNames(scope),
);
```

The three read scopes are `UsernameFeedScope.listings`, `events` and `tokenEvents`. None grants inventory, publication or signing access.

| Method | Data and limits |
| --- | --- |
| `listings(cursor: ..., limit: ...)` | Active offers with name, revision, gross price and expiry. Keep the original object for buy or cancel. Refresh expired or changed offers before review. |
| `events(cursor: ..., limit: ...)` | Finalized `minted`, `listed`, `cancelled` and `sold` events. Deduplicate by transaction hash and log index across pages. A listing or sale includes its price and revision. |
| `tokenEvents(cursor: ..., limit: ...)` | Optional `UsernameTokenFeed` capability. Public token events with 64-digit lowercase hex keys and no spellings. Includes events for undisclosed names. |
| `saleQuote(gross)` | Rust-calculated Uplink fee and proceeds, in the same units as the gross. Network gas is separate. |

Start with no cursor. Request 1–50 entries per page, default 20. Pass `nextCursor` unchanged to the same method on the same host. A null cursor ends the feed. A null **page** means the read is unavailable. An empty page can still carry a cursor if all spellings were undisclosed. Restart from page one after a failed read or a grant or index change. Each method has its own cursor.

The adapter checks chain 143 and the pinned collection. Two configured Monad RPC endpoints must both confirm the relay's block hash at a finalized height within five minutes of the device clock. These public checkpoint requests can reveal the device's network address to RPC providers. They send no names, account IDs, wallet addresses or cursors. The app relies on the official relay for event membership and completeness. Check the owner, listing revision, restrictions, price and deadline on chain again before signing.

For batch deliveries, the collection's `Minted` buyer is the companion. Check the pinned companion's `Registered` event and final transfer for delivery. Never label the companion as the new owner.

### Public spellings and privacy

The contract records a name key. The app checks every published spelling against that key using Rust. For a missing spelling, the native host may supply up to 256 canonical names explicitly shared with this client. Matching is local. Uplink sends no shortlist to the relay or RPC providers. Named pages omit unresolved rows. The key-only feed never reads the shortlist. A key can still be linked to a known spelling. Never present a guess as a registration.

Only the **currently bound account** can publish or withdraw a spelling. Uplink's host-only `publishUsernameSpelling` helper requires native confirmation of the exact name and action. The app checks the live on-chain binding after confirmation. The official directory checks the authenticated account again. Transfer or unbinding hides the association. Anyone who saw the published spelling may have saved it. Explain that before asking the holder to publish. Marketplace packages have no publication method.

The reviewed app can wire a visibility control to the following call. The first prompt should name the action and the audience. For example, “Publish @maya to the public marketplace? Anyone can connect this spelling to its on-chain activity and keep a copy.” Withdrawing it hides the spelling from future index results.

```dart
final accepted = await publishUsernameSpelling(
  name: canonicalName,
  publish: makePublic,
  generation: () => authorized() ? currentGeneration : null,
  confirm: showNativeSpellingDisclosure,
);
```

Refresh the listing after acceptance. If the answer is unavailable, keep the previous state marked unconfirmed. A visibility change never approves a listing, sale or purchase.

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

## One transaction per reviewed batch

The new [UsernameBatches](../../packages/uplink_plugin_sdk/lib/username_marketplace.dart) service is optional and separate from the individual Wallet queue. The companion needs deployment, code verification, an enabled issuer and a reviewed native wallet integration before payment can go live. This SDK addition makes no changes to the portable format, local API methods or existing contracts.

Try the [offline example](../../packages/uplink_plugin_sdk/example/username_marketplace_demo.dart) from an Uplink checkout with dependencies installed. It checks a four-name import, one review, a gift, a skipped row and refund, the next quote, sale proceeds and two pages of activity. It uses simulated data and no wallet.

```sh
dart --packages=.dart_tool/package_config.json packages/uplink_plugin_sdk/example/username_marketplace_demo.dart
```

Use [BatchExample](../../packages/uplink_plugin_sdk/example/username_marketplace.dart) in a Flutter prototype. Trigger each action from a separate button. Keep the quote and its receipt together for the life of the review.

1. **Import** one name per line or a two-column CSV with optional `username,recipient` header. A blank recipient means the selected payer. A gift requires an explicit Monad wallet address. Never guess a recipient from an account key or tagged handle.
2. **Check** with `preview(text)`, which calls `quote(items)` for up to 32 rows. Preserve input order. Show every row and its status. A duplicate spelling excludes every copy, including copies with different recipients. Only `available` rows contribute to this transaction. Use the single-name flow for `upgrade`.
3. **Review** the payer in native UI, each destination, expiry, `prepaidWei`, `maximumGasWei` and `maximumTotalWei`. A preview without a fee cap cannot be submitted. On a deliberate press, pass the same quote instance to `review(shown)`. Uplink checks the grant and terms again. A declined or replaced quote needs a fresh request.
4. **Track** with `refresh(receipt)`. A null response or timeout proves no transaction outcome. Stop automatic retries and check Wallet. A pending receipt keeps its charge and refund unknown. The latest in-memory ticket lasts up to one hour within the same grant.
5. **Reconcile** one result per input row. `excluded` never entered this transaction. `minted` and `gifted` each cost 1 MON. A `skipped` row refunds its prepaid MON. A verified revert or known rejection before broadcast gives `failed`. Gas remains separate. After settlement, offer a separate action to bind a retained name and choose it as primary.
6. **Continue** with `next(shown, settled)` on a new user action. It requests another quote for `deferred` rows only. Each chunk receives a new review and transaction. Never replay pending, skipped or failed rows automatically.

The contract ceiling is 50 items. The SDK accepts 32 rows for checking. The initial signed-in issuer policy allows **1–3 unoccupied names per authorization and 12 starts per account per hour**. Honor lower live limits and any retry delay. Do not split requests to bypass a quota. A quote with no available rows cannot proceed.

### Wiring a trusted host

The app can use [usernameBatchCheckout](../../lib/plugins/username_checkout.dart) to connect the built-in wallet, signed-in directory and Rust approval verifier. It requires an active account, a verified companion address and code hash, and the built-in Monad mainnet wallet. External-wallet batch checkout is unavailable. The host supplies two native prompts. The first allows a short hold and disclosure of payer and destination addresses to the issuer. The second approves the exact payment and gas cap. A read-only check sends names only.

```dart
// Inside the reviewed app integration. Pass only the resulting service to the plugin.
final UsernameBatches batches = usernameBatchCheckout(
  purchase: activePurchase,
  generation: (scope) => permitted(scope) ? currentGeneration : null,
  hold: showDestinationReview,
  pay: showPaymentReview,
  submitted: trackNativeTransaction,
);
```

Use the same generation object for both grants within the active session. Invalidate it on a grant change. Save the submitted hash in the native wallet for reconciliation even if the plugin closes. The adapter uses `premiumBatchLookup` for the list and `premiumBatch` for the approved chunk. The issuer can lower the chunk limit or return a preview with payments disabled.

The wallet pins the [chain 143 deployment](https://github.com/UplinkMessenger/contracts/blob/main/deployments/username-batch-mainnet.json)
at `0x3706ba2996fb2e59e2c2c86136d9a6d2d3a525e1` with runtime Keccak-256
`0x4ca104fa289d69a7f6d0000f8a049f644daf2a6bb6093e57c01cb69eee915d79`.
Build overrides use `UPLINK_COLLECTIBLE_BATCH` and `UPLINK_COLLECTIBLE_BATCH_CODEHASH`.
Uplink's issuer uses the matching `GHOST_COLLECTIBLE_BATCH` and
`GHOST_COLLECTIBLE_BATCH_CODEHASH`. Keep those settings out of plugin configuration.
Each pair identifies the reviewed chain 143 companion and the Keccak-256 hash of its deployed
runtime, both in lowercase 0x hex. The issuer keeps batch payments disabled until rollout approval.
A missing wallet pin makes checkout unavailable. A relay limit of zero allows preview only.
The hold endpoint requires the same helper and exact reviewed recipients on every retry.
A skipped row can keep a hold open until expiry, so wait for a fresh eligible quote before
suggesting another chunk.

For other reviewed distributions, create one [UsernameBatchHost](../../lib/plugins/username_batches.dart) per approved client. Keep session, issuer data, wallet selection and settlement verification inside Uplink.

- `session(scope)` grants quote and registration separately. Bind the grant to the account, selected payer, chain 143, pinned companion address and policy revision. Replace the generation on every sign-out, wallet switch or grant change.
- The optional `preview(items, session, current)` handles read-only access. Return `UsernameBatchCheck(rows: rows, expiresAt: expiry)` for the canonical candidates in order. Skip holds and authorization.
- `check(items, session, current)` requires both grants. Return the same row format. Ask for consent before starting a hold. Keep the native preparation private and return `UsernameBatchCheck.fromApproval(rows: rows, authorization: prepared, approval: prepared.approval)`. Use the Rust approval for the exact selected rows and destinations. Mark excess eligible rows `deferred`.
- `confirm(order, current)` shows a native review with actual payer, network, recipients, fees, deadline and refund behavior. Recheck the grant after each asynchronous operation.
- `submit(review)` uses `review.order.authorization`. Check `review.allowed()` immediately before signing. Retain the signed transaction hash inside Uplink for reconciliation. After finality pass the Rust verifier's result for that exact transaction to `review.settleVerified(settlement)`. Use `review.failed()` only for a proven revert or known rejection before broadcast.
- `refresh(review)` checks finality only. A timeout must not retry signing. Neither raw transaction data, issuer signatures nor private wallet details belong in plugin responses.

## Checkout and transfer rules

- A checkout hold lasts ten minutes. Retrying does not extend it. Expiry releases the hold. A hold gives no ownership or right to message as that name.
- A signed-in user can start in Uplink. After public registration opens, a portal visitor can prove control of a wallet for an eligible reservation. A wallet-only reservation gives no access to an existing Uplink account.
- One wallet can hold several premium aliases. A person can choose one bound alias as primary. A transfer clears the old binding. The recipient must prove control and bind the name to their own identity. The original account keeps its messages, verification, contacts, keys and permissions.
- Wallet ownership and sales can be public on-chain. The [existing username record](../payments/onchain-usernames.md) has a different privacy model. Its identity key rotation must never be used for a sale.

### Verify the live connection

From the Uplink app checkout, run the opt-in production check with
`UPLINK_LIVE=1 flutter test --no-pub test/live/username_market_live_test.dart`.
It creates a temporary installation key, reads all three feed types through the signed account
hub, checks the issuer limit and verifies the deployed helper against both Monad endpoints.
It creates no hold and sends no transaction. Use the offline demo for local development.

## Monad mainnet terms

Target chain ID **143**. The [native network pins](../../lib/wallet/username_chain.dart) identify the existing directory `0xc7d1a734ebe3dfffa1327dcfaa1df4558a13d8ea` and collection `0x914c2cc6966be297b95217a4eac0799e6896afbf`. See the [collection source](https://github.com/UplinkMessenger/contracts/blob/main/src/UplinkCollectibles.sol) and [mainnet implementation](https://github.com/UplinkMessenger/contracts/blob/main/src/UplinkCollectiblesMainnet.sol) for the interfaces and events. Neither address is the new batch companion. Keep all live payment controls disabled until the host verifies the network, deployed contracts, accepted tokens and registrar activation. A testnet hold neither authorizes a mainnet transaction nor establishes mainnet ownership.

| Operation | Amount and fee |
| --- | --- |
| Direct mint | **1 MON plus gas**. USDC is for resale only. |
| Sponsored Stardust mint | **5,000 SDUST** to the treasury for one name, when available. |
| Sponsored Stardust sale | At least **5,000 SDUST**. The seller receives the gross less **3%** for Uplink, rounded down to base units. |
| Direct Uplink sale | The buyer pays the listed gross amount in MON or USDC. Uplink deducts **3%** and pays the seller the remainder. |
| External sale | ERC-2981 quotes a 3% royalty. An external marketplace decides whether to honor it. Never add a second royalty to an Uplink settlement. |
| Gift | No sale price or Uplink fee. Network gas can apply. |

For a **100 USDC** Uplink sale, display **3 USDC** in fees and **97 USDC** in seller proceeds. The buyer pays **100 USDC** plus applicable network gas. Use the host's confirmed quote. The collection contract rounds the fee down to whole base units and requires at least 34 base units per sale.

Use `BigInt` for base units and revisions. One MON is `1000000000000000000` units and one USDC is `1000000` units. Encode large integers as decimal strings across JSON boundaries. One SDUST is `1000000000000000000` units. Keep `UsernamePrice` for direct MON or USDC offers. Stardust uses the separate native marketplace handoff.

The sponsor covers contract submission and can fund the network fee shortfall on a reviewed approval. Uplink may request an exact SDUST allowance or an approval for a single username. Unused approvals can stay active. The person must separately approve a purchase, listing or cancellation in Wallet.

## Exercise the boundaries

```sh
# From the author kit
dart test test/username_tool_test.dart

# From the app with matching core and kit
flutter test --no-pub test/plugins/username_stardust_test.dart test/api/api_methods_test.dart
flutter test --no-pub test/plugins/username_batches_test.dart test/plugins/username_feed_test.dart test/plugins/username_market_directory_test.dart
flutter test --no-pub test/plugins/username_marketplace_test.dart test/plugins/username_tool_test.dart test/plugins/username_registrations_test.dart

# From services/relay
dart test test/market_pack_test.dart
```

Include distinct tagged handles sharing a base, tagged input rejected by collectible search, priority before and after day 90, disabled mainnet checkout, declined consent, stale listings, account changes during confirmation and delayed settlement in your test fixtures.
