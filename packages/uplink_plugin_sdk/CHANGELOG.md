# Change log

## Unreleased

- Added the optional `UsernameBatches` service for a reviewed chunk of names, explicit gift addresses, maximum checkout cost, native approval and per-row results. The existing `UsernameRegistrations` queue still works with older hosts and individual mints.
- Added `UsernameMarketFeed` for paged active listings, finalized market events and integer MON or USDC fee quotes. The host supplies a trusted index and settlement checks. No new methods are required on existing implementations.
- Added a [runnable offline example](example/username_marketplace_demo.dart) and [integration guide](../../docs/plugin-guides/username-marketplace.md). Companion registration requires a deployed and verified helper, eligible issuer and enabled native wallet integration. The portable author kit retains its existing lookup handoff.
