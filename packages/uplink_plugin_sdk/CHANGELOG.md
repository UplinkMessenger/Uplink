# Change log

## Unreleased

- Added the optional `UsernameBatches` service for a reviewed chunk of names, explicit gift addresses, maximum checkout cost, native approval and per-row results. The existing `UsernameRegistrations` queue still works with older hosts and individual mints.
- Added `UsernameMarketFeed` for paged active listings, finalized market events and integer MON or USDC fee quotes. The app connects to the official relay index and checks finalized checkpoints against both pinned Monad providers. No new methods are required on existing implementations.
- Added the optional `UsernameTokenFeed.tokenEvents()` reader for activity without spelling disclosure. Only a verified bound account may separately approve publication through the native host.
- Added a [runnable offline example](example/username_marketplace_demo.dart) and [integration guide](../../docs/plugin-guides/username-marketplace.md). Companion registration requires a deployed and verified helper, eligible issuer and enabled native wallet integration. The portable author kit retains its existing lookup handoff.
