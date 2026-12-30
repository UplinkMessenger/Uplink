# Stardust on Monad mainnet

**Prepared for review · 29 December 2026.** The live account service and the client pin still use testnet. This is an internal review. The contracts and operating procedure still need independent review before real value is enabled.

## Accounts and authority

| Job | Monad mainnet address or rule |
| --- | --- |
| Permanent owner of token and bridge | Existing premium username Safe `0x39fe23CbFaB7DF7Df07940749596Dc210BAE6D06`, two approvals from the same three owners |
| Deploy and fund | Existing treasury `0xBEb2836305Ef8a5D8968200e344C8CC709252A45` |
| Sponsor user transactions | Dedicated payer `0xE960525a3073300df4918Dc6883EffF60aE99B0d`, staged and disconnected |
| Authorize mints | Separate production voucher signer. No MON required to sign vouchers |
| Emergency pause | Separate funded guardian. Only the Safe can unpause |
| Relay proofs | Remain on chain 10143 with a separate testnet payer |

Two public RPCs matched the recorded threshold and every signer. The plan checks the premium registry owner, the marketplace treasury and the sorted signer set. Rotating a Safe owner requires reviewing both membership pins. No Safe signer or treasury key belongs on the relay. Keeping all three owners on one machine remains a shared risk.

The payer is also the token's designated spender. It submits wallet-authorized purchases and transfers and pays gas for bridge claims. Its key alone cannot sign a voucher, spend another wallet's tokens without its signature, or change roles. Keep its balance small. There is no lifetime fiat spending cap or automatic top-up. Before funding, verify recovery of the staged credential using the operator's secure backup procedure and compare its derived public address with the table. Do not place credentials in a checkout, command line, support ticket or log.

## Balances and launch claims

* V2 is the authoritative transferable ledger. Use every nonzero balance at a single finalized block, down to one base unit. Include transfers to unlinked wallets. Check any holder that is a contract or exchange on testnet for custody on mainnet before approval. The same address on two chains does not establish that a contract is usable on both.
* V1 was retired with its tokens left in place. The relay records three completed v1 migration payouts totaling 65,772. The old design also identifies 600 test-tool units. Adding v1's 66,372 again would duplicate migrated balances. Use the v2 balance snapshot only.
* Keep existing off-chain balances, locks, debt, referrals, unissued earnings and wallet history. Existing welcome gifts keep their original conditions. A mainnet launch stops new automatic 1,000 grants.
* Wallet → Stardust → Launch bonus is an explicit claim. Opening the page reads status. The authenticated endpoint accepts only `{"claim":false}` or `{"claim":true}`. The relay supplies the linked wallet, verified phone record and signed-in account. One allocation per account, phone and wallet, first 1,000 claims, 5,000 each. The full campaign would mint 5,000,000, subject to the shared billion-token cap. Existing gifts do not count against those slots.
* The relay records the allocation and pending payment together. During the next 90 days the bonus stays off-chain and cannot be spent, withdrawn, transferred or paid out early by the ordinary jobs. At maturity both clocks must agree. Recheck identity before signing. Changed or missing details put the reward on hold for manual recovery. Preserve the slot and original wallet. Never reassign it or approve a second claim. Record a review outcome separately until a reviewed recovery procedure is available.
* This relies on prior SMS verification, not a new code on every claim. Different valid phones can still belong to one person. Admission and the 90-day wait are enforced by the account service. The bridge authenticates the signer and imposes payment limits. It cannot independently verify phones or enforce an off-chain eligibility decision. Back up the single writer's state and keep it private.
* The bridge accepts one redemption per voucher ID. Renewal uses the same ID. A launch slot's ID is stable across restarts. The watcher reads confirmed receipts before retrying and checks pause state, claim status and budget before paying gas. Investigate inconsistent records against finalized events. Never clear a ledger to restart a failed migration.
* Premium username bindings replace the legacy testnet verification display and publisher. Free names and the existing premium namespace policy stay in place. Circle passes and network proofs have separate deployments.

## Rehearsal and cost

The read-only rehearsal at finalized block **92,485,442** reconciled **71,659 SDUST in eight wallets**. A separate check of the relay found 4,604 retained locks representing 4,602,100 SDUST. These counts can change. No funds were frozen. Deployment estimates used placeholder public role addresses, which must never be used for deployment.

Both mainnet providers estimated 2,316,140 and 1,621,347 gas at a quoted 102 gwei. Together that is about 0.402 MON, before gas margin, Safe setup and guardian funding. At that quote a 200,000 gas payout costs 0.0204 MON, or 20.4 MON for 1,000 successes. At the 500 gwei ceiling, allow 100 MON for those 1,000 payouts. Retries, regular earnings and spends are extra. If each existing lock separately caused a mint, that alone would add about 93.92 MON at the observed quote. Re-estimate at cutover using [Monad's gas rules](https://docs.monad.xyz/developer-essentials/gas-pricing).

The bridge starts with room for 500,000 SDUST and refills that much per day. Up to 50,000 can be paid per voucher. If 1,000 bonuses mature together, 100 fit immediately and the rest need about nine more days in an otherwise idle queue. The 90 days are the earliest eligibility time. Monitor payer balance, confirmation lag, queue age, review count, mints, spends, rate limits and alarms.

## Offline rehearsal and approval gates

From the contracts checkout, use public addresses only, one per line. These tools never sign. Use an archival source that can read the chosen finalized block. Supply the full holder list or include the transfer log scan with `--scan-from 86764027`. A partial holder set fails the supply check.

```sh
npm ci --ignore-scripts
forge test --offline
python3 -m unittest discover -s tool
python3 tool/stardust_snapshot.py --block "$BLOCK" --holders addresses.txt --output snapshot.json
python3 tool/stardust_snapshot.py --block "$BLOCK" --verify snapshot.json --rpc "$SECOND_TESTNET_RPC"
python3 tool/stardust_plan.py snapshot.json --guardian "$GUARDIAN" --signer "$VOUCHER_SIGNER"
```

1. Obtain explicit cutover approval and separate production signing credentials. Stop new testnet grants and spends. Reconcile completed payouts, holds, open deposits, moves and withdrawals. Stop the writer and securely back up the whole directory. Use the stopped v2 watcher's final reconciled block as the snapshot height. Wait for finality and pin its hash. Pausing the bridge does not freeze ERC-20 transfers. Publish the exact boundary. Activity after that block stays on testnet.
2. Repeat the snapshot with two providers and verify exact supply, all holdings, source block hash and commitment. Review the pinned bytecode, deployment nonce, roles, cost and expected addresses. Any difference requires a new plan. The constructor has a size and gas limit. If it no longer fits, stop for a new import design.
3. **Only with authorization** deploy the token and then bridge from the treasury using the approved manifest and reviewed arguments. Check the verified source, immutable snapshot, supply, holders and addresses again. The existing Safe approves `setMinter(bridge)` and `setSpender(payer)` on the token. Verify both receipts and all live roles. Do not send deployment funds to Safe signers.
4. In the relay checkout, stage files from a private, stopped backup into a fresh private directory. This only creates candidate replacement files plus input checksums. No secrets are needed.

```sh
umask 077
dart run tool/stardust_mainnet_stage.dart "$BACKUP" "$NEW_DIR" "$TOKEN" "$BRIDGE" "$FIRST_MAINNET_BLOCK" "$BLOCK"
```

5. Review every accounting total against the backup. Use a working copy of the full data directory. Replace only `stardust_v2.json` and `stardust_bridge.json` with the staged ledgers and add `stardust_import.json`. The preflight checks its source height against the deployed token and its destination against the configured contracts. Keep the audit and untouched backup offline. Retain handles, accounts, wallet links, locks, bucket history and prior transfer records. Restore the old service only before any mainnet activity. After any issuance, pause and reconcile on-chain events before recovery.
6. Use `GHOST_STARDUST=1`, `GHOST_STARDUST_LOCKS=1`, `GHOST_STARDUST_CHAIN=143`, `GHOST_STARDUST_LAUNCH=1`, the reviewed `GHOST_STARDUST_SNAPSHOT_HASH` and two comma-separated HTTPS providers in `GHOST_STARDUST_RPC`. Supply the verified `GHOST_STARDUST_V2_TOKEN`, `GHOST_STARDUST_V2_BRIDGE` and `GHOST_STARDUST_V2_FROM_BLOCK`. Configure distinct `GHOST_STARDUST_SIGNER_KEY_FILE`, `GHOST_STARDUST_GUARDIAN_KEY_FILE` and `GHOST_STARDUST_PAYER_KEY_FILE`, and `GHOST_PROOFS_PAYER_KEY_FILE` for the existing proof service. Keep tips disabled until a separate escrow review. Remove legacy name mirror settings. Never reuse signing credentials across these roles.
7. Only after verification replace `ACTIVE` in `native/core/src/money/stardust/deployment.rs` with chain 143 and the exact mainnet token and bridge. Regenerate with `make core`, align explorer assertions with the verified deployment, run signing, wallet, relay and binding checks and coordinate the client rollout with the service. Verify that old clients reject the new signing domain and review the first real payout before general access.
