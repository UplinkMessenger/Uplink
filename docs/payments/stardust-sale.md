# Buying Stardust with USDC

**Monad mainnet, chain 143.** [StardustSale](https://monadscan.com/address/0x692B0fF75a7583E01C758421850AA4f7E9583d5B) has a verified runtime and a Safe-approved December pilot. The wallet requires a fully backed first activation and checks the approved recipient, current availability and locked price before review and again before signing. The [live token and bridge](stardust-mainnet.md) stay in place. Never send money directly to a contract or the proceeds wallet to buy Stardust.

## What the buyer sees

The wallet offers **Buy Stardust** on eligible direct desktop and direct Android builds when a linked Monad wallet and a verified deployment are available. Browser, iOS and store builds are excluded. Android requires the direct distribution flag. The built-in wallet and a connected Monad wallet use the same review.

1. Choose a 1,000, 2,000, 5,000 or 10,000 SDUST pack at the pilot rate, or select **Custom amount** and enter USDC. See the whole SDUST received at the current Uplink rate. The pilot rate is **2,000 SDUST per USDC**. At that rate the smallest exact amount is 0.0005 USDC. Network fees in MON can make very small purchases impractical.
2. If needed, separately review and sign a reset of an old allowance, then approve the exact USDC amount for the verified sale. The approval stays until used or revoked. It does not deliver Stardust. Each transaction has its own maximum network fee.
3. Review the payer, sale, USDC recipient, rate, total, SDUST and network fee before signing the purchase. Quotes expire and do not hold stock. A changed rate requires a fresh review. The sale transfers existing SDUST to the payer and USDC to the proceeds wallet atomically. A revert can still cost gas.
4. Wait for a confirmed receipt. After a timeout, reopen the receipt and check the original hash. If a connected wallet sent a payment but returned no hash, check that wallet's history before trying again. Never sign again to check a payment.

The Rust [checkout](../../native/core/src/money/stardust/sale.rs) selects the chain, assets, treasury, spender and code hash. It validates fixed-point amounts, creates the reviewed calls and checks transaction evidence. The app [reads finalized state](../../lib/wallet/stardust_sale_chain.dart) from two providers, [coordinates signing and recovery](../../lib/wallet/stardust_purchase.dart) and [draws the wallet flow](../../lib/ui/wallet/stardust_buy.dart). Local signing requires a readable recovery record before broadcast. A successful purchase needs matching USDC and SDUST events. Neither an approval nor a locally displayed amount credits a balance.

## Source of inventory and proceeds

The sale is one-way and offers no cash-out, price floor or guaranteed resale. The [2-of-3 Safe authorized](https://monadscan.com/tx/0xd6e6ac393bd6a4c6a66fe177b6a878a8129a62be56a76b192897c6ae659ac876) a **one-time 50,000 SDUST** allocation from within the existing 1 billion outstanding token cap. The pilot can collect **25 USDC gross** at sellout. Do not use rewards, locked balances or migrated funds. No automatic daily mint or refill is authorized.

* The existing 2-of-3 Safe manages the reserve. Publish the allocation ID, budget approval, bridge claim, supply reconciliation, deposit, verified bytecode and activation separately. The sale cannot issue tokens.
* The immutable recipient is **`0xBEb2836305Ef8a5D8968200e344C8CC709252A45`**. That wallet receives USDC directly. Its owner can choose the recipient for later server reimbursements, including a personal wallet. Record the expense, amount and separate transaction hash. The Safe cannot recover or restrict money after it reaches this single-key wallet.
* At [block 135363292](https://monadscan.com/block/135363292) the token reported **98,524 SDUST total supply**. The reserve Safe and proceeds wallet each held zero SDUST. Recheck balances, pending obligations and hard limits before any allocation. Total supply alone does not show committed rewards.
* Use [Circle's native USDC address for Monad](https://developers.circle.com/stablecoins/usdc-contract-addresses) and the existing mainnet SDUST. The contract repository contains `StardustSale.sol`, `STARDUST_SALE.md`, an unsigned allocation template and an offline Rust budget planner. Publish a completed record for each approved allocation. A proposal or simulation does not grant approval.

## Capacity and reward protection

The Safe [cancelled the proposed increase](https://monadscan.com/tx/0xb5cbc63e28589c3eae48a8ea10f5aff43582ffc97d8d0727716c91c190b476aa) before approval. The December pilot shares the existing 500,000 SDUST budget. Only the monitored issuer may submit it after reconciling all payable rewards, confirming a full budget and an unused allocation ID on two providers, and reserving supply for unissued obligations. The one 50,000 claim leaves 450,000 immediately available. With no other claims, full capacity returns in two hours and 24 minutes. The refill restores claim capacity only. It does not mint more inventory.

Approval locks this deployment to 50,000 SDUST lifetime sales, even if someone donates more tokens. The price cannot change. The steps below describe a separate future program requiring a new deployment, review and Safe decisions.

After measuring the pilot, the proposed upper limits are 2,000,000 new SDUST per rolling day and **60,000,000 per UTC calendar month**. Count the pilot toward its month. Require a fresh Safe approval each month, zero by default, with no carryover. Reserve room for all unpaid commitments. Count in-flight vouchers once. Only issue against demonstrated demand after deducting unsold stock. A full day would need up to 2,500,000 combined bridge capacity and 40 separate sale claims at the current per-claim maximum. The issuer must enforce these allocations and reconciliations. The sale enforces a separate rolling delivery limit, including for recycled inventory.

The rolling limit counts the current hour and 24 preceding hours, so sales can consume capacity for up to 25 hours. The proposed limit gives **up to 1,000 USDC per day**, subject to funds and demand. At full issuance a 31-day month runs out of new stock allowance after 30 full days. A 28-day month allows 56 million at most. Across a non-leap year the nominal ceilings permit up to 716 million new sale tokens and 182.5 million rewards. Before burns that is **89.85% of the cap in one year**, excluding prior supply. Actual timing and supply headroom can reduce it. Do not budget against expected future burns. Returning existing tokens to inventory avoids new issuance but still consumes the rolling sale limit.

## Fair price review

Assume USDC trades at one US dollar for planning, a $20 monthly bill, 1,000 GB delivered and a VPN price of 200 SDUST per GB. The bill works out to $0.02 per GB. At the proposed price, paid tokens cost 0.10 USDC per GB. Users can also pay with earned tokens. Those payments generate no new USDC.

| Share of traffic covered by newly bought tokens | Gross USDC attributed to that traffic | After the $20 bill only |
| --- | ---: | ---: |
| 10% | 10 | −10 |
| 20% | 20 | 0 |
| 50% | 50 | 30 |
| 100% | 100 | 80 |

Count revenue once at sale. The table models steady demand and excludes unused credits, inventory shortfalls, payment timing, network subsidies, operations and taxes. Add [Vultr's overage](https://docs.vultr.com/support/platform/billing/what-is-the-bandwidth-overage-rate) only for traffic outside the plan and outside the estimated bill. At the proposed price 1,000 USDC daily would need new purchases equivalent to 10,000 paid GB daily or 400 username upgrades daily. Capacity cannot produce that demand.

Review price quarterly using paid and earned usage, new sales, unsold stock, outstanding rewards, actual delivered GB, hosting, support and gas. If cost coverage is strong, consider reducing the service price in SDUST before raising new issuance. Give buyers advance notice of any rate change. For a future nonpilot deployment, the contract requires at least 48 hours between scheduling a new rate and applying it. Stop selling if inventory or accounting cannot be verified.

## Username parity

A 5,000 SDUST username would cost **2.50 USDC** in freshly purchased tokens, plus gas. The [sponsored route](stardust-usernames.md) has separate activation and funding requirements. The proposed MON registrar targets $2.50 total including the existing 1 MON base, plus gas. Use [fresh, confidence-checked oracle observations](https://docs.pyth.network/price-feeds/core/best-practices) and a short signed quote. The [Rust price model](../../native/core/src/money/collectibles/monad/name_target.rs) is for planning. The companion registrar verifies issuer authorization and exact payment. It does not authenticate a dollar price itself.

The existing collection and batch registrar still take **1 MON per name**. Before switching prices, review the new registrar and independently validate quotes, update the issuer and wallet, stop issuing legacy authorizations, let outstanding authorizations expire and migrate or pause the old batch checkout. Keep account eligibility, free handles, reservation holds, ownership and transfer rules intact. Do not advertise parity while a cheaper authorized path remains open.

## Verification

Run `make core`, `make analyze` and `dart analyze native/core/dart`. Run `flutter test --no-pub test/ui/wallet test/wallet test/stardust test/l10n_test.dart`. The tests exercise the production pins with the public runtime in `test/wallet/fixtures/stardust_sale_runtime.hex`, simulated RPC replies and a test wallet. They cannot broadcast a real payment.

The contracts repository includes the [deployment evidence](https://github.com/UplinkMessenger/contracts/blob/main/deployments/stardust-sale-mainnet.json), a [Safe walkthrough](https://github.com/UplinkMessenger/contracts/blob/main/docs/STARDUST_PILOT_SAFE.md) and an opt-in fork test. The fork at block 135368246 exercised the deployed token implementations using test balances and local state. It verified exact transfer events, zero remaining allowance, delivery and unchanged supply. Uplink's checks are internal. Independent review is still outstanding.
