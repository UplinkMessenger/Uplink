# GitHub previews

Add GitHub under **Settings › Plugins › Discover** or use **Install** above a pasted GitHub repository link. The suggestion requires no network access. Closing it dismisses it on this device. GitHub is an optional bundled Flutter plugin for the native apps.

A link is drawn as a line or a card, as chosen in **Settings › Work apps** ([Work apps](work-apps.md)). Public cards work immediately. For private repositories, sign in through your browser. You don’t need to create a personal access token.

1. Open **Settings › GitHub › GitHub accounts** and choose **Sign in with GitHub**. Uplink copies a one-time code and opens [GitHub’s device page](https://github.com/login/device).
2. Choose the GitHub account you want, paste the code and approve **Uplink Link Previews**. Only enter a code from a sign-in you started yourself. Return to Uplink and check that your username appears.
3. Select **Choose private repositories** to [install the app](https://github.com/apps/uplink-link-previews/installations/new) on the repositories you want to preview. If your organization has already installed it, you only need access to those repositories. Some organizations require owner approval.
4. Repeat sign-in with another browser account to connect more accounts. Signing in again with the same account updates its credentials.

## Access and storage

[Uplink Link Previews](https://github.com/apps/uplink-link-previews) requests read-only permissions. Metadata covers repository summaries, Issues covers issue cards, Pull requests covers PR cards and Contents covers commits. **Other sign-in options** still accepts a [fine-grained personal access token](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/managing-your-personal-access-tokens).

Uplink requests previews from GitHub on each viewer’s device. It tries the most recently connected account first, then the other accounts, then anonymous access. Only the original URL goes into the message. Uplink keeps previews in memory for three minutes and clears them on account changes.

Access and refresh tokens stay in the device vault under the current Uplink account. Uplink [renews browser sign-ins](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/refreshing-user-access-tokens) when needed. If GitHub can no longer renew access, sign in again. Disabling the plugin keeps account connections. **Sign out** removes an account from the device. You can also revoke access in [GitHub settings](https://github.com/settings/apps/authorizations).

## Building and testing

Native builds use UplinkMessenger’s public client ID by default. For a separate GitHub App, enable [device flow](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app#using-the-device-flow-to-generate-a-user-access-token), leave expiring tokens enabled and request the read permissions above. Build with `--dart-define=UPLINK_GITHUB_CLIENT_ID=...` and `--dart-define=UPLINK_GITHUB_APP_SLUG=...`. Use the app’s public URL slug for the installation link. Never include a client secret, private key or user token in the build.

Run `flutter test --no-pub test/plugins/github_plugin_test.dart` for the offline fixtures. For a live check, use two GitHub accounts with disjoint private repositories and a second Uplink viewer without access. Confirm each authorized card loads, then disconnect one account. Its private cards should disappear while the other account and public previews continue working. The second viewer should see no private details.
