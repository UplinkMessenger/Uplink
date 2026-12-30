# Sponsored premium usernames

**Implementation status** · Disabled by default. The [Monad mainnet registrar](https://github.com/UplinkMessenger/contracts/blob/60d01c3a4aacb152be720d720ea04c3bb6f3b242/deployments/stardust-usernames-mainnet.json) was funded with 5.25 MON and activated by the Safe at block 135366993. The relay and wallet require a separate rollout. The existing [Stardust deployment](stardust-mainnet.md) and username collection remain in place.

## In Wallet

A signed-in account uses its linked built-in wallet on Monad mainnet. Choose a single eligible name, hold it, and select **5,000 SDUST** during checkout. A currently held free name follows the existing upgrade rules. The existing ten-minute hold, protected names and account checks still apply. The launch bonus becomes usable after its 90-day lock ends and the tokens arrive in the linked wallet. The relay checks the finalized token balance. A pending award cannot pay for a name.

In **Wallet → Usernames**, open **Stardust listings** to browse public offers or look up a specific name to check an offer addressed to your wallet. Choose **Manage listing** on an owned name to list it publicly, limit it to one buyer address, or cancel. A private sale restricts the buyer. Settlement on Monad is public.

| Action | Approval and outcome |
| --- | --- |
| Register or upgrade | Approve exactly 5,000 SDUST and separately sign the purchase. The treasury receives 5,000 SDUST and the wallet receives the username in one transaction. |
| List | Approve the one NFT and sign the price, permitted buyer, expiry and current ownership record. The wallet accepts whole SDUST from 5,000 through 1 billion. A listing can run up to 30 days. |
| Buy | Approve exactly the asking price and sign the purchase. The treasury receives 3% rounded down to token base units. At 5,000 SDUST, the seller receives 4,850 and the treasury receives 150. |
| Cancel | Sign the cancellation. Wait for confirmation before relying on it. An earlier sale can still settle first. |
| Link | After delivery the owner reviews a separate wallet transaction. The purchase includes a capped MON credit for this step. Account links are public and clear when the name moves. |

The existing MON checkout remains available separately. This first version limits sponsored orders to the built-in wallet and one name at a time. The web portal, third-party wallets, Ledger and batch transactions retain their previous payment options. App Store restrictions still apply. [Plugin and local API integrations](../plugin-guides/username-marketplace.md) can discover terms and request a wallet screen. They cannot supply transaction data or sign for a user.

## Funding and failure behavior

* The existing collection charges 1 MON on every mint. The companion pays this from its reserve to the existing treasury ending in 2A45. All 5,000 SDUST also go to that treasury. No tokens are burned and no new token spender role is required.
* The dedicated relay payer submits checkout, resale and cancellation. For a separate approval, the wallet signs the exact allowance or single-token authorization. The relay verifies it and tops up only the missing MON for that transaction. The reviewed maximum is 90,000 gas at up to 200 gwei, or 0.018 MON. A wallet that already has sufficient MON covers its own approval fee.
* An approval is separate from the order. Someone can abandon checkout and retain a top-up. An unused approval persists until used or revoked. Uplink refuses to overwrite a different nonzero token allowance. Check and revoke the old allowance before approving another amount. A settled purchase delivers ordinary MON for linking, up to 0.05 MON. Fees can rise after checkout. If the credit is insufficient, wait for a lower fee before linking.
* Default rolling 24-hour limits apply independently to account and wallet. Three approval grants and twelve order submissions are available per identity, subject to 150 grants and 300 order submissions across the relay. Cancellations count as orders. The contract has a separate daily cap on successful registrations and purchases, reset at UTC midnight.
* The account relay must be the single writer of `username-sponsor-143.json`. Keep this journal through restarts. It records order hashes before broadcast and retains recent attempts for seven days. Restore the matching journal after an outage. Losing it also loses replay and rolling-limit history. The public index holds names for public offers only. Lookups verify the owner and listing again before a purchase.
* On uncertain submission, check the original request or signed order digest. Never automatically submit a second payment or switch to MON. The wallet requires finalized transaction evidence and checks delivery against current ownership. A known hash with no receipt needs investigation if it remains missing.

## Before enabling

1. In the contracts repository review `src/UplinkStardustRegistrar.sol`, its ABI and `docs/STARDUST_CHECKOUT.md`. Rehearse with the intended collection, SDUST, treasury, payer, guardian and Safe. Confirm available reserve, daily limit, link credit and independent checks of the deployed runtime bytecode. The registrar starts paused.
2. Fund the reserve through `fund()` and budget the payer separately. A registration requires 1 MON plus the configured linking credit in the reserve. A resale draws just the credit. For example, with a 0.05 MON credit, 10 registrations and 10 resales draw 11 MON from the reserve before replenishment. Ten MON of that reaches the collection treasury. Payer gas and approval credits are additional.
3. Pin the address, runtime Keccak-256 and link credit in wei using the three matching settings below. Never use test fixtures for deployment. Check both RPC providers and verify that the collection, token, treasury, payer, price, 3% fee, minimum and reserve match.
4. The token owner Safe controls activation. The owner or guardian can pause. Enable the account relay with `GHOST_STARDUST_REGISTRATION=on` only after verification. To suspend new orders, pause the registrar and keep the relay available for status checks and cancellation. Direct owner cancellation is also available on the contract.

| Account relay environment | Flutter build define | Monad mainnet value |
| --- | --- | --- |
| `GHOST_STARDUST_REGISTRAR` | `UPLINK_STARDUST_REGISTRAR` | `0xa1a72f5f9627564996b74ff770f470410e53ac04` |
| `GHOST_STARDUST_REGISTRAR_CODEHASH` | `UPLINK_STARDUST_REGISTRAR_CODEHASH` | `0xe82fe006d95d70a77af79fb3ef6258e3aed3564880527c767c3940b391247bea` |
| `GHOST_STARDUST_LINK_CREDIT` | `UPLINK_STARDUST_LINK_CREDIT` | `50000000000000000` |

## Offline checks

The core and relay carry identical vectors for registration, approvals and resale. Replay them when changing the ABI. The focused wallet tests use disposable accounts and simulated RPCs.

```sh
flutter test --no-pub test/wallet/username_chain_test.dart test/wallet/username_purchase_test.dart test/wallet/username_market_test.dart
flutter test --no-pub test/ui/wallet/wallet_username_market_test.dart test/ui/people/collectible_names_test.dart test/plugins/username_stardust_test.dart
(cd services/relay && dart test test/premium_sponsored_test.dart test/stardust_registrar_test.dart)
```
