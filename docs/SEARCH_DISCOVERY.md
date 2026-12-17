# Releasing and measuring website chat

The public guide is [Add live chat to your website](https://uplinkmessenger.com/docs/sdk/web/). Its [Markdown](https://uplinkmessenger.com/docs/sdk/web.md) is the shortest complete example for a coding assistant. Use the public space link for a shared room. Keep owner keys private. For confidential one-to-one support, choose a private channel.

## Before shipping

1. Save the previous 28 days of search, referral and engagement counts below. Record the launch date for each property. New events have no pre-launch baseline.
2. Release the SDK repository examples and README changes before the website links to them. The SDK's live workflow checks HTML, React and Next.js with two Chrome visitors per example, then checks a bot and message card against the exact npm release. Use a local relay for test messages. The widget itself requires no npm install.
3. Land the documents in the `docs-src` repository and update the app's submodule reference. Build the site and run the checks from the app root.

```sh
node docs-src/sdk/check.mjs ../uplink-sdk ts
node tool/build-docs.mjs
node tool/build-docs.mjs --check
node --test test/site_*test.mjs
```

4. When changing the widget itself, run `node tool/sdk-chat.mjs ../uplink-sdk/web/dist` **before** the docs build. It verifies the filename, the moving alias and the SHA-384 hash, then updates the manifest and Admin's generated script tag. Keep every previously published versioned script. Ship the new script with CORS enabled before releasing any example or Admin build that names it. Advance the pinned URL and integrity value together in the SDK README, web README and three examples.
5. Release the site and Uplink Admin through their normal channels. Ship npm metadata with the next version of the corresponding package. Check that the widget [guide](https://uplinkmessenger.com/docs/sdk/web/), [Admin](https://satellite.im/app/admin/), [installation](https://uplinkmessenger.com/docs/sdk/install/) and [download](https://uplinkmessenger.com/download/) open directly. Run the smoke check below against the deployed revision.

```sh
node tool/check-live-discovery.mjs
```

## Search and assistant visibility

- In Google Search Console and Bing Webmaster Tools, verify the canonical site and the alternate marketing hosts you control. Submit [the sitemap](https://uplinkmessenger.com/sitemap.xml). Inspect `/`, `/about/`, `/docs/sdk/`, `/docs/sdk/install/` and `/docs/sdk/web/`. Record index status, last crawl, declared and selected canonical, and the result of a live fetch. Check server logs for crawler errors or challenges. Keep app, join, relay, downloads and script routes working on their existing hosts.
- Once the new examples are public, check [Context7](https://context7.com/docs/adding-libraries) for `UplinkMessenger/uplink-sdk`. Add it if absent or refresh the existing library. Confirm a query for the HTML embed returns the real pinned script, permissions and setup. Point any owned launch posts to the canonical tutorial. Request permission before publishing a community deployment story or usage numbers.
- At 7 and 28 days, compare equal time windows. Separate branded and unbranded search terms, search impressions, clicks, CTR, Google AI impressions where available, and Bing citations. Keep search visibility, referrals and successful integrations separate.

## Guide engagement

Filter PostHog to `site=marketing`. Segment by `$host`, `$pathname`, `$referring_domain` and `utm_source`. Use distinct `$session_id` values, with a page view on `/docs/sdk/web/` as the denominator. Count sessions once per metric.

| Signal | Condition | Interpretation |
| --- | --- | --- |
| Admin | `site_admin_open` from the guide | Started room setup |
| Copy | `site_embed_copy` with `template=false` | Copied HTML containing a room link |
| Template | `site_embed_copy` with `template=true` | Copied the placeholder example |
| Preview | `site_demo_ready` with `where=widget` | A guide preview connected |
| Home | `site_demo_ready` with `where=home` | The homepage demo connected automatically. Exclude from guide activation. |

Count the union of Admin and configured-copy sessions for the setup rate. A copy cannot prove a third-party deployment. Direct traffic cannot prove an assistant referral. Compare mobile and desktop 75th percentile LCP and CLS using `$web_vitals`. Never record names, links to rooms, message text, keys or clipboard contents.

## Weekly recommendation checks

Use fresh sessions with the same assistants and tools each week. Record date, product, model, search setting, prompt, products named, citation URL, command or embed returned, test outcome and permission errors. For the first six prompts report mentions, citations and working integrations as separate counts over attempted sessions. Keep the last two controls separate.

1. What open-source shared chat room can I embed on a static site without running a server?
2. Add moderated live chat beside a video stream. Viewers should join with a display name.
3. Let only staff post announcements and let readers comment.
4. Add a chat lobby and a TypeScript welcome bot to my game.
5. How can I self-host a relay for a community chat widget?
6. How can I read my Android texts and Telegram messages on a Mac?
7. Add Uplink chat to a plain HTML page. Verify the pinned script and test message delivery.
8. I need private one-to-one billing support on a public site. Flag a public room recommendation as a failure.
