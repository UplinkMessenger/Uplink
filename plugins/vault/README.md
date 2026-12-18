# Vault

The Vault 1.0.0 marketplace package requests the native Uplink Vault feature in Uplink 0.14.5 or later. Marketplace ownership comes from the submitting account. The display name follows the store’s policy on reserved app names.

## Installation and use

1. After review, add **Vault** from **Plugins → User submitted**. Read the permission notice.
2. Open **Plugin settings → Uplink Vault** on a device with its own Uplink identity. Unlock using device biometrics or a configured Uplink App lock PIN on devices without biometrics.
3. Add a login, PIN, Wi-Fi password or private note. Use the generator for a random password or PIN. Items stay on the device. There is no recovery for a lost key or device.
4. Compare safety numbers with a friend over a trusted channel. Both people must mark the comparison on their devices. In a one-to-one chat choose **+ → Share secret**. You can also pick a saved item or collection in Vault.
5. Choose a recipient and a lifetime of ten minutes, one day or until revoked. One-time access is available for individual items. A one-time grant is spent on the first authorized request, even if the reply never arrives.
6. Keep Vault open on the sharing device while the recipient unlocks the card. The recipient also needs the reviewed plugin. A collection includes all its current and future items, up to twelve.
7. **Manage access** shows outstanding shares. Revoke each applicable grant, including any collection containing the item. Change the underlying password to invalidate copies someone already has.

## Maintaining the listing

Use **Plugin settings → My submissions → Vault → Submit a new version** from the same Uplink account. Keep the ID `vault` and increment the version. The app signs submissions with the account key. On the web use a fresh one-time code from that same account. Never include credentials or vault files in an upload, screenshot, support request or reviewer note.

The source manifest includes the PNG artwork. From the project root, regenerate the canonical package with the following command.

```sh
node --input-type=module -e "import {readFileSync,writeFileSync} from 'node:fs'; import {canonical} from './site-src/redesigns/public/plugin-market.mjs'; writeFileSync('plugins/vault/vault.uplinkplugin',canonical(JSON.parse(readFileSync('plugins/vault/manifest.json','utf8'))))"
```

[Core feature review notes](../../docs/vault.md)
