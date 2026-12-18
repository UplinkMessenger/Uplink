# Uplink Messenger for iOS 0.14.6 (310)

On 18 December 2026, Apple finished processing build 310 with no warnings or errors. App Store Connect showed build 310 as valid and selected in the [0.14.6 draft](https://appstoreconnect.apple.com/apps/6842636103/distribution/ios/version/inflight). The draft remained in Prepare for Submission. Apple has not reviewed the app.

This release starts from 902d65a45. Changes that landed later on main are outside the signed package. The iOS build number is overridden so the other platforms keep their own version.

## Rebuilding

Run `IOS_BUILD_NUMBER=310 tool/build-ios-store.sh ipa` in a clean release checkout with the signing profile installed. Use the next unused number for a new upload. The script resolves the pinned native runtime hook in a disposable directory under build/ios, verifies the local override, then restores the normal dependency resolution. It omits the model runtime that is disabled on iOS. A separate temporary copy of the location plugin enables its foreground-only setting for Swift Package Manager. The script fails if the archive still references the background location authorization method. The shipping entry point is lib/main.dart.

## Store setup on 18 December 2026

- Apple accepted the build for internal TestFlight testing. The private group contains build 310 only. App Review has not started.
- A production test using the app’s account and messaging code verified password sign-in from a fresh client, restored mutual test contacts and delivered encrypted messages in both directions. The relay accepted a sample message for offline delivery. Recheck the login and contact before review. Offline delivery is temporary.
- Pricing is free. Of 175 storefronts, 173 are selected. France and mainland China are excluded pending documentation. Selection alone does not establish eligibility. The EU trader declaration remains an account-level decision.
- The questionnaire includes user-generated content, messaging and shared location. The age override is 13+ in line with the minimum in the terms. Apple applies regional and older OS ratings. The publisher confirmed third-party content rights.
- The encryption answers describe standard algorithms implemented outside the operating system and no French distribution. Reassess when changing the implementation or territories. The App Store Connect answer does not establish a US export classification. See [Apple’s documentation table](https://developer.apple.com/help/app-store-connect/reference/app-information/export-compliance-documentation-for-encryption/).
- The implementation in `packages/uplink_crypto/lib` uses AES-256-GCM, P-256 key agreement, HKDF-SHA256 and Argon2id for password-derived keys. The forward secrecy protocol can also combine ML-KEM-768 with P-256. See [the public source](https://github.com/UplinkMessenger/uplink-crypto). Keep the encryption review with the exact distribution package.

## Checks before submission

1. On an iPhone and iPad, install build 310 through TestFlight. Start with different disposable usernames. Test adding a contact, two-way messaging, offline delivery, notifications on a locked device, calls, background audio, recording consent and microphone and camera refusals. Verify account recovery and delete only a disposable account.
2. Have the designated reviewer open the synthetic test in **Plugins → Admin → Reports of people**, confirm it decrypts and mark it done. Verify real reports can be investigated and actioned within the 24 hours promised in the terms. Exercise filtering and blocking with independent accounts.
3. Verify server-side retention after deletion, including username history, pending mail, push tokens, synchronized data, shared media and backup expiry. Confirm the privacy disclosures remain accurate. Reassess the packaged privacy manifest on every new build.
4. Check international eligibility, export obligations and the version release setting before submission. The draft originally used automatic release after approval.

## Reference

[Review guidelines](https://developer.apple.com/app-store/review/guidelines/) · [App privacy](https://developer.apple.com/app-store/app-privacy-details/) · [Account deletion](https://developer.apple.com/support/offering-account-deletion-in-your-app/) · [Export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/)

## Test results

The approval pass ran 234 Flutter tests, 109 relay tests and two additional client deletion tests. The deletion tests check that the username can be reclaimed, the account and both backups are gone, the local keys are wiped and a lost acknowledgement can be retried. These used an isolated relay.

Two targeted Flutter runs passed 169 and 137 tests respectively. A separate run with the App Store flag and build number 310 passed 99 tests, including repeats from these runs. The first covered store controls, analytics consent, sign-up, paid surfaces, contacts, abuse reporting, blocking, moderation, recording and standalone storage. The second covered account lifecycle, recovery and approval, safety numbers, blocking flows, marketplace consent and recording controls. Static analysis of lib found 25 informational issues and no warnings or errors. The documentation check covered 107 pages.

## Binary and listing verification

- The signed package uses SDK 27.1, deployment target 16.0, production push and the audio background mode. It has no packet tunnel extension, test entry point or local relay override.
- SHA-256 is `c2462fc9f1cd7f4c54c2780cd9f5867f3bf4bd88b026de0c8aa9f57ab59521c2`.
- Apple flagged the location SDK in the earlier build 309 with ITMS-90683. The signed replacement retains foreground pin sharing and has no reference to requestAlwaysAuthorization. The 595 Flutter assets and privacy manifests were identical across the two packages.
- The store variant disables wallet startup and paid-action prompts, hides referral and VPN surfaces and requires fresh consent for usage sharing. The normal navigation, account, chat and call views remain available.
- A clean iOS simulator reached a signed-in account without a password over a local relay. Production tests used separate fictional accounts.
- The English listing and private review notes were read back. The review contact is saved privately. Each of the three screenshot sets has four native-resolution views in order. App Store Connect returned matching checksums and complete delivery states for all twelve images.
- Screenshots use fictional chats, poll votes and participants in the actual app views. The test harness supplied voice-room state and simulated a declined notification permission. No customer content or production call was captured. The images were converted to opaque RGB at their native sizes.
- Public URLs responded successfully for [support](https://uplinkmessenger.com/docs/feedback/), [terms](https://uplinkmessenger.com/docs/terms/) and [privacy](https://uplinkmessenger.com/docs/privacy/). The three revised pages and their text and search entries were published and verified.

## Published App Privacy responses

The ten data types below are linked to the user. None are used for tracking. Usage sharing starts off on the store build.

| Data | Purpose |
| --- | --- |
| Name, emails or text messages, photos or videos, customer support, other user content | App functionality |
| User ID and device ID | App functionality and analytics |
| Product interaction, performance data and other diagnostic data | Analytics |

Build 310’s app manifest covers seven types. The next build adds messages shared in reports, screenshots attached to feedback and other user-submitted content for app functionality, matching the published ten categories. Recheck service-side processing and third parties before changing this inventory. [Apple’s data definitions](https://developer.apple.com/app-store/app-privacy-details/) explain which uses to include.

## Simulator follow-up for 310

On an iPhone 17 Pro and a 13-inch iPad Pro running iOS 27.0, the store-configured client signed in to the two test accounts and restored each contact. With a local relay, username-only registration, two-way messaging, queued delivery across a relaunch, blocking, unblocking and both in-app deletion confirmations passed. An iPad circle, poll and vote also worked. The server removed both active accounts but retained prior usernames and synchronized records. Verify the server cleanup before release.

A separate production reply sent during a full sign-out was missing after the recipient signed back in. Retest that path, including key rotation and delivery. The next build also skips the automatic Alpha Testers invitation visible in the production conversation view. These checks used simulator builds, so physical notification delivery and call media still need verification.
