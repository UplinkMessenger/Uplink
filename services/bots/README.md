# Uplink hosted bots

The native Old School RuneScape integration offers **Keep tracking while offline** when a user registers the first players. The default is device tracking. Hosting requires a compatible app and a Mixed text Space where the organizer can write and delegate. This service does not accept plugin code, user-supplied URLs or free-form message bodies.

## Delivery

1. The organizer signs a short-lived request to prepare a bot. The service creates a fresh agent key. The client delegates to that agent for one Space for at most 30 days and creates a separate mailbox key pair.
2. The app signs the mailbox invitation and sends it through the encrypted Space. Registration requires a relay acknowledgement. The service receives the signed delegation, public recipient key, opaque identifiers and the roster. It never receives the organizer's private key, the Space seed, the chat token or the mailbox private key.
3. The worker requests public stats from Jagex. The first successful check for a player sets the baseline silently. On a skill increase it signs a native card with the agent key and encrypts it to the mailbox public key. The database commits the new high-water marks and the sealed event together. Clients can all be closed.
4. A compatible client opening the Space gets the retained invitation through the relay or its encrypted local cache. It fetches sealed events over HTTPS, checks the room, epoch, membership, write and delegation rights, identity and expiry, and passes verified cards through normal Space admission and duplicate suppression. Members do not need to install the plugin to read cards on a compatible client.

The service knows the public names, levels and gains it processes. Names, levels and agent signing keys are encrypted at rest using a separate systemd credential. The database also holds public keys, identifiers, grants, timestamps and counters. Reads by agent ID return ciphertext and sequence information. Events use a fresh ephemeral P-256 key, HKDF and authenticated encryption bound to the agent, room and sequence. A key change or expired grant prevents new imports under the old invitation. Previously imported cards stay in history.

## Operating limits

- Up to five new names per change, 25 per job, one job per owner and room, three jobs or drafts per signing key. The service caps active jobs and drafts at 100 and players at 250.
- The worker processes one due player at a time. A successful check schedules the next check at least five minutes later. Provider throttling, load and Hiscores refresh delays can extend this interval.
- The client reads on invitation and about once a minute while the Space is active. It keeps up to eight active invitations per Space. Each job retains up to 256 sealed events for up to 30 days. Receipt on a fresh device depends on relay retention of the invitation and a still-valid grant. This is an encrypted inbox, not a push notification service.
- **Stop tracking** deletes the job, signing key and roster. Previously generated ciphertext ages out separately. If a client is offline, reconnect to confirm the stop. Unattached drafts expire after ten minutes. Hosting ends at the signed expiry even if the client never reconnects.

## Deploy and verify

The production entry point is [hosted.py](hosted.py). The primary website proxy forwards only `/bots/v1/*` to loopback port 18804 and overwrites the client-address header. The service uses Python 3 with `cryptography`, SQLite and [systemd](uplink-bots.service). Deploy from the bootstrapped repository with the usual box credentials.

```sh
python3 -B test/services/bots/test_hosted.py
flutter test --no-pub --dart-define=BOT_INTEROP=true test/agents/agents_delegation_test.dart --plain-name 'hosted cards'
node tool/release/deploy-bots.mjs
curl -fsS https://deepspaceshipping.co/bots/v1/health
```

The deploy script preserves the credential in `/etc/uplink-bots/store.key`, backs up the prior unit, code and proxy configuration, checks local and HTTPS health, and reloads Caddy. Keep the credential separate from the database in `/var/lib/uplink-bots`. Never copy either into release artifacts. The main relay runs independently.

The [Dart pilot](server.dart) and [its queue](progress_feed.dart) are local test fixtures with a different protocol. Production clients use the signed API and encrypted inbox above.
